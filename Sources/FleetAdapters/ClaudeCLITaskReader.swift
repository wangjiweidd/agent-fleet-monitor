import Foundation
import FleetCore

/// A process snapshot excludes arguments and environment variables (which may contain keys).
public struct LocalAgentProcess: Sendable {
    public let pid: Int32
    public let tty: String
    public let startedAt: Date
    public let executable: String
    public init(pid: Int32, tty: String, startedAt: Date, executable: String) {
        self.pid = pid; self.tty = tty; self.startedAt = startedAt; self.executable = executable
    }
}

/// Native Claude session registry + bounded, incremental transcript metadata.
/// No login store, peer key file, RPC socket, or external service is accessed.
public enum ClaudeCLITaskReader {
    private static let lock = NSLock()
    private static var cursors: [String: TranscriptCursor] = [:]
    private static var previous: [String: [String: AgentTaskRecord]] = [:]

    public static func read(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            now: Date = Date(), processes: [LocalAgentProcess]? = nil) throws -> [AgentTaskRecord] {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let root = home.appendingPathComponent(".claude/sessions")
        guard fm.fileExists(atPath: root.path) else { return [] }
        let snapshot = try processes ?? processSnapshot()
        let byPID = Dictionary(snapshot.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let projectRoot = home.appendingPathComponent(".claude/projects")
        let folders = Array((try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? []).prefix(512)
        let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey])
        var records: [String: AgentTaskRecord] = [:]
        var liveIDs = Set<String>()
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX"); utc.timeZone = TimeZone(secondsFromGMT: 0)
        utc.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        for file in files where file.pathExtension == "json" {
            guard (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 100_000 < 16_384,
                  let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (object["pid"] as? NSNumber)?.int32Value,
                  String(pid) == file.deletingPathExtension().lastPathComponent,
                  let sid = object["sessionId"] as? String, UUID(uuidString: sid) != nil,
                  let cwd = object["cwd"] as? String,
                  let process = byPID[pid],
                  ["claude", "claude.exe"].contains(URL(fileURLWithPath: process.executable).lastPathComponent) else { continue }
            // PID reuse must never attach an old task to a new process, even another Claude.
            if let start = object["procStart"] as? String, let date = utc.date(from: start) {
                guard abs(date.timeIntervalSince(process.startedAt)) < 2 else { continue }
            } else if let start = (object["startedAt"] as? NSNumber)?.doubleValue {
                guard abs(Date(timeIntervalSince1970: start / 1000).timeIntervalSince(process.startedAt)) < 30 else { continue }
            } else { continue }
            let id = "claude:" + sid
            liveIDs.insert(id)
            let transcript = folders.map { $0.appendingPathComponent(sid + ".jsonl") }
                .first { fm.fileExists(atPath: $0.path) }
            var observation = TranscriptObservation()
            if let transcript {
                let cursor = cursors[transcript.path] ?? TranscriptCursor()
                try cursor.update(transcript)
                cursors[transcript.path] = cursor
                observation = cursor.observation
            }
            let raw = object["status"] as? String ?? ""
            let state: AgentTaskState
            switch raw {
            case "busy", "working", "running": state = .running
            case "idle", "ready", "waiting_input", "waitingInput":
                state = observation.state == .failed ? .failed : .waitingInput
            case "waiting_permission", "waitingApproval", "waiting_approval": state = .waitingApproval
            case "completed": state = .completed
            case "failed", "error": state = .failed
            case "interrupted": state = .interrupted
            default: state = .unknown
            }
            let timestamp = (object["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            let updated = max(Date(timeIntervalSince1970: timestamp / 1000), observation.updatedAt)
            let explicitName = object["nameSource"] as? String != "derived" ? object["name"] as? String : nil
            let goal = checkpointGoal(home: home, sessionID: sid) ?? observation.title
            let title = clean(explicitName ?? goal.map { "任务：" + $0 } ?? "Claude Code 会话", limit: 100)
            records[id] = AgentTaskRecord(id: id, provider: .claude, title: title,
                projectPath: observation.cwd ?? cwd, state: state, updatedAt: updated,
                source: "claude-cli-sessions", activity: observation.activity,
                terminalTTY: process.tty == "??" ? nil : process.tty, runnerPID: pid)
        }
        // Process disappearance is positive evidence of an interrupted active terminal task.
        for (id, old) in previous[home.path] ?? [:] where !liveIDs.contains(id) {
            var ended = old
            if old.state.isActive {
                ended.state = old.state == .running ? .interrupted : .idle
                ended.updatedAt = now
                ended.activity = old.state == .running ? "终端进程已结束" : old.activity
            }
            if ended.updatedAt >= now.addingTimeInterval(-14 * 86_400) { records[id] = ended }
        }
        previous[home.path] = records
        let activePaths = Set(records.values.filter { $0.state.isActive }.map { String($0.id.dropFirst(7)) })
        cursors = cursors.filter { activePaths.contains(URL(fileURLWithPath: $0.key).deletingPathExtension().lastPathComponent) }
        return records.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    private static func processSnapshot() throws -> [LocalAgentProcess] {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,tty=,lstart=,comm="]
        var environment = ProcessInfo.processInfo.environment; environment["LC_ALL"] = "C"
        process.environment = environment
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw TaskReadError.unavailable }
        return parseProcessSnapshot(String(decoding: data, as: UTF8.self))
    }

    static func parseProcessSnapshot(_ output: String) -> [LocalAgentProcess] {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current; formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 7, whereSeparator: { $0.isWhitespace })
            guard parts.count == 8, let pid = Int32(parts[0]),
                  let date = formatter.date(from: parts[2..<7].joined(separator: " ")) else { return nil }
            // ps aligns its final column; split(maxSplits:) retains that padding in the remainder.
            let executable = String(parts[7]).trimmingCharacters(in: .whitespacesAndNewlines)
            return LocalAgentProcess(pid: pid, tty: String(parts[1]), startedAt: date, executable: executable)
        }
    }

    private static func checkpointGoal(home: URL, sessionID: String) -> String? {
        let path = home.appendingPathComponent(".claude/checkpoints/" + sessionID + ".summary.md")
        guard ((try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 100_000) < 16_384,
              let text = try? String(contentsOf: path, encoding: .utf8) else { return nil }
        var found = false
        for line in text.components(separatedBy: .newlines) {
            let stripped = line.replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "# \t"))
            if stripped == "任务目标" { found = true; continue }
            if found && !stripped.isEmpty { return clean(stripped, limit: 100) }
        }
        return nil
    }

    fileprivate static func clean(_ text: String, limit: Int) -> String {
        var result = text.replacingOccurrences(of: "sk-[A-Za-z0-9_-]+", with: "[已隐藏]", options: .regularExpression)
        result = result.replacingOccurrences(of: "(?i)Bearer\\s+\\S+", with: "Bearer [已隐藏]", options: .regularExpression)
        result = result.replacingOccurrences(of: "(?i)(api[_-]?key|auth[_-]?token|password|secret)\\s*[:=]\\s*[^\\s,;]+", with: "$1=[已隐藏]", options: .regularExpression)
        return String(result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}

private struct TranscriptObservation {
    var title: String?
    var activity: String?
    var cwd: String?
    var updatedAt = Date.distantPast
    var state: AgentTaskState = .unknown
}

private final class TranscriptCursor {
    var observation = TranscriptObservation()
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0
    private var pending = Data()
    private var discarding = false
    func update(_ path: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let currentInode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        if size < offset || inode != currentInode {
            offset = 0; pending.removeAll(); discarding = false; observation = TranscriptObservation()
        }
        inode = currentInode
        let file = try FileHandle(forReadingFrom: path); defer { try? file.close() }
        try file.seek(toOffset: offset)
        var remaining = 8 * 1024 * 1024
        while remaining > 0, let chunk = try file.read(upToCount: min(64 * 1024, remaining)), !chunk.isEmpty {
            offset += UInt64(chunk.count); remaining -= chunk.count
            var start = chunk.startIndex
            for end in chunk.indices where chunk[end] == 10 {
                append(chunk[start..<end])
                if !discarding { observe(pending) }
                pending.removeAll(keepingCapacity: true); discarding = false
                start = chunk.index(after: end)
            }
            append(chunk[start..<chunk.endIndex])
        }
    }
    private func append(_ data: Data.SubSequence) {
        guard !discarding else { return }
        if pending.count + data.count > 128 * 1024 { pending.removeAll(keepingCapacity: true); discarding = true }
        else { pending.append(contentsOf: data) }
    }
    private func observe(_ line: Data) {
        guard let rec = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = rec["type"] as? String, ["user", "assistant", "system", "api-request"].contains(type) else { return }
        if let cwd = rec["cwd"] as? String { observation.cwd = cwd }
        if let timestamp = rec["timestamp"] as? String {
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: timestamp) { observation.updatedAt = max(observation.updatedAt, date) }
        }
        if type == "api-request" { observation.state = .running; return }
        if rec["subtype"] as? String == "api_error" || rec["isApiErrorMessage"] as? Bool == true {
            observation.state = .failed; observation.activity = "最近请求失败"; return
        }
        guard let msg = rec["message"] as? [String: Any] else { return }
        let blocks = msg["content"] as? [[String: Any]] ?? []
        let text = msg["content"] as? String ?? blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined(separator: " ")
        if type == "user" {
            guard !blocks.contains(where: { $0["type"] as? String == "tool_result" }),
                  !text.isEmpty, !text.hasPrefix("<"), !text.hasPrefix("[Image:") else { return }
            // Keep the first substantive task request rather than later acknowledgements.
            if observation.title == nil || (observation.title?.count ?? 0) < 20 {
                observation.title = ClaudeCLITaskReader.clean(text, limit: 100)
            }
            observation.state = .running
        } else if type == "assistant" {
            if !text.isEmpty { observation.activity = ClaudeCLITaskReader.clean(text, limit: 160) }
            else if let tool = blocks.first(where: { $0["type"] as? String == "tool_use" }) {
                let name = tool["name"] as? String ?? ""
                if observation.activity == nil {
                    observation.activity = ["Bash": "执行命令", "Read": "读取文件", "Write": "写入文件", "Edit": "修改文件"][name] ?? "调用工具"
                }
            }
            observation.state = msg["stop_reason"] as? String == "end_turn" ? .completed : .running
        }
    }
}
