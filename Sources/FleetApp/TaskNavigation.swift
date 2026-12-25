import AppKit
import Foundation
import FleetCore

/// Open the existing session, with no prompt, new task, import or CLI resume command.
@MainActor
enum TaskNavigation {
    static func destination(for task: AgentTaskRecord) -> URL? {
        // Terminal sessions must not open a different desktop-account thread.
        guard !task.isTerminalTask else { return nil }
        switch task.provider {
        case .codex:
            guard task.id.hasPrefix("codex:"), UUID(uuidString: String(task.id.dropFirst(6))) != nil else { return nil }
            return URL(string: "codex://threads/" + String(task.id.dropFirst(6)))
        case .claude:
            guard let id = task.desktopSessionID, id.hasPrefix("local_"),
                  UUID(uuidString: String(id.dropFirst(6))) != nil else { return nil }
            var url = URLComponents(); url.scheme = "claude"; url.host = "code"; url.path = "/continue"
            url.queryItems = [URLQueryItem(name: "session", value: id)]
            return url.url
        case .workBuddy:
            guard task.id.hasPrefix("workbuddy:") else { return nil }
            let id = String(task.id.dropFirst(10))
            let numericID = !id.isEmpty && id.count <= 32 && id.utf8.allSatisfy { (48...57).contains($0) }
            guard UUID(uuidString: id) != nil || numericID else { return nil }
            return URL(string: "workbuddy://chat/" + id)
        case .gemini:
            guard task.source == "gemini-desktop-tasks", let id = task.desktopSessionID,
                  (1...128).contains(id.utf8.count), id.utf8.allSatisfy({
                      (48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || $0 == 45 || $0 == 95
                  }), task.id.hasPrefix("gemini:"), task.id.hasSuffix(":" + id) else { return nil }
            // Present in the installed client's Handoff/deep-link routes.
            return URL(string: "googlegemini://conversation/" + id)
        default: return nil
        }
    }

    static func canOpen(_ task: AgentTaskRecord) -> Bool {
        task.isTerminalTask || destination(for: task) != nil || isAntigravityTask(task)
    }

    static func help(for task: AgentTaskRecord) -> String {
        if task.isTerminalTask { return "点击切到原终端窗口和标签页" }
        if isAntigravityTask(task) { return "点击打开 Antigravity App；具体会话需在 App 内选择" }
        return canOpen(task) ? "点击打开对应任务" : "此任务暂无直接跳转入口"
    }

    /// Returns an actionable error, or nil after the navigation request succeeds.
    /// Process inspection and Apple Events run off the UI thread, only after a click.
    static func open(_ task: AgentTaskRecord) async -> String? {
        if task.isTerminalTask || task.provider == .codex {
            do {
                let tty = try await Task.detached(priority: .userInitiated) {
                    try TaskTerminalNavigation.terminal(for: task)
                }.value
                if let tty {
                    let applications = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                    let bundleID = try await Task.detached(priority: .userInitiated) {
                        try TaskTerminalNavigation.focus(tty: tty, runningApplications: applications)
                    }.value
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                        NSApp.yieldActivation(to: app)
                        _ = app.activate(options: [])
                    }
                    return nil
                }
                if task.isTerminalTask { return "对应 CLI 会话已结束或原终端窗口已关闭，无法定位。" }
            } catch { return error.localizedDescription }
        }
        if let url = destination(for: task) {
            return NSWorkspace.shared.open(url) ? nil : "对应 App 未安装或会话跳转入口不可用。"
        }
        if isAntigravityTask(task) {
            let bundleID = "com.google.antigravity"
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                NSApp.yieldActivation(to: app)
                if app.activate(options: []) { return nil }
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return "未找到 Antigravity App，请先安装或打开它。"
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                return nil
            } catch { return "无法打开 Antigravity App，请在 Finder 中检查安装位置。" }
        }
        return "此任务暂无可用的窗口跳转入口。"
    }

    private static func isAntigravityTask(_ task: AgentTaskRecord) -> Bool {
        task.provider == .antigravity && task.source == "antigravity-desktop-tasks"
    }
}

/// Resolve live identities afresh: cached PIDs/TTYs can belong to a different task later.
enum TaskTerminalNavigation {
    static func terminal(for task: AgentTaskRecord,
                         home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String? {
        if task.source == "claude-cli-sessions" {
            guard task.id.hasPrefix("claude:"), let pid = task.runnerPID, pid > 1,
                  UUID(uuidString: String(task.id.dropFirst(7))) != nil else { return nil }
            let registry = home.appendingPathComponent(".claude/sessions/\(pid).json")
            guard (try? registry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 16_384 < 16_384,
                  let data = try? Data(contentsOf: registry),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (record["pid"] as? NSNumber)?.int32Value == pid,
                  record["sessionId"] as? String == String(task.id.dropFirst(7)),
                  let process = try process(pid: pid),
                  ["claude", "claude.exe"].contains(process.executable) else { return nil }
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
            if let start = record["procStart"] as? String, let date = formatter.date(from: start) {
                guard abs(date.timeIntervalSince(process.startedAt)) < 2 else { return nil }
            } else if let start = (record["startedAt"] as? NSNumber)?.doubleValue {
                guard abs(Date(timeIntervalSince1970: start / 1000).timeIntervalSince(process.startedAt)) < 30 else { return nil }
            } else { return nil }
            return normalizedTTY(process.tty)
        }
        guard task.provider == .codex else { return nil }
        let cay = task.source == "codex-cay-local-turns"
        let prefix = cay ? "cay:" : "codex:"
        guard task.id.hasPrefix(prefix), UUID(uuidString: String(task.id.dropFirst(prefix.count))) != nil else { return nil }
        let lock = home.appendingPathComponent(cay ? ".codex-cay" : ".codex")
            .appendingPathComponent("thread-writer-locks/" + String(task.id.dropFirst(prefix.count)) + ".lock")
        guard FileManager.default.fileExists(atPath: lock.path) else { return nil }
        // lsof returns only owners of this exact session file, never process arguments or environment.
        let owners = try command("/usr/sbin/lsof", ["-t", "-nP", lock.path])
        guard owners.status == 0 || owners.status == 1 else { throw Failure("暂时无法核对 CLI 窗口，请稍后重试。") }
        var terminals = Set<String>()
        for pid in Set(owners.output.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }) where pid > 1 {
            if let process = try process(pid: pid), process.executable == "codex",
               let tty = normalizedTTY(process.tty) { terminals.insert(tty) }
        }
        guard terminals.count <= 1 else { throw Failure("该会话对应多个终端，暂时无法确定原窗口。") }
        return terminals.first
    }

    static func normalizedTTY(_ value: String) -> String? {
        let name = value.hasPrefix("/dev/") ? String(value.dropFirst(5)) : value
        guard name.hasPrefix("ttys"), !name.dropFirst(4).isEmpty,
              name.dropFirst(4).allSatisfy({ $0.isASCII && $0.isNumber }), name.count <= 12 else { return nil }
        return "/dev/" + name
    }

    static func focus(tty: String, runningApplications: [String]) throws -> String {
        guard let tty = normalizedTTY(tty) else { throw Failure("无法识别该任务的终端窗口。") }
        for bundleID in ["com.googlecode.iterm2", "com.apple.Terminal"] where runningApplications.contains(bundleID) {
            let script = bundleID == "com.googlecode.iterm2" ? iTermScript : terminalScript
            let result = try command("/usr/bin/osascript", ["-e", script, tty], timeout: 12)
            if result.status != 0 {
                if result.output.contains("-1743") {
                    throw Failure("请在“系统设置 → 隐私与安全性 → 自动化”中允许 Agent Fleet Monitor 控制终端，然后重试。")
                }
                throw Failure("无法切换终端窗口，请确认终端仍在运行并重试。")
            }
            if result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "opened" { return bundleID }
        }
        throw Failure("未找到原终端标签页；当前支持 iTerm 和系统终端。")
    }

    private static func process(pid: Int32) throws -> (tty: String, startedAt: Date, executable: String)? {
        let result = try command("/bin/ps", ["-p", String(pid), "-o", "tty=,lstart=,comm="])
        guard result.status == 0 else { return nil }
        let parts = result.output.split(maxSplits: 6, whereSeparator: \.isWhitespace)
        guard parts.count == 7 else { return nil }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current; formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        guard let date = formatter.date(from: parts[1..<6].joined(separator: " ")) else { return nil }
        let executable = String(parts[6]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(parts[0]), date, URL(fileURLWithPath: executable).lastPathComponent)
    }

    private static func command(_ executable: String, _ arguments: [String], timeout: Double = 4) throws -> (status: Int32, output: String) {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment; environment["LC_ALL"] = "C"; process.environment = environment
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
        do { try process.run() } catch { throw Failure("无法读取终端窗口信息，请稍后重试。") }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        let output = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit(); deadline.cancel()
        guard process.terminationReason == .exit, output.count <= 65_536 else {
            throw Failure("定位终端窗口超时，请稍后重试。")
        }
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    // Select only existing objects. No keystrokes, shell commands, or new sessions.
    static let iTermScript = """
        on run argv
            set targetTTY to item 1 of argv
            with timeout of 8 seconds
                tell application id "com.googlecode.iterm2"
                    repeat with targetWindow in windows
                        repeat with targetTab in tabs of targetWindow
                            repeat with targetSession in sessions of targetTab
                                if tty of targetSession is targetTTY then
                                    select targetSession
                                    select targetTab
                                    set miniaturized of targetWindow to false
                                    select targetWindow
                                    activate
                                    return "opened"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
            end timeout
            return "missing"
        end run
        """

    static let terminalScript = """
        on run argv
            set targetTTY to item 1 of argv
            with timeout of 8 seconds
                tell application id "com.apple.Terminal"
                    repeat with targetWindow in windows
                        repeat with targetTab in tabs of targetWindow
                            if tty of targetTab is targetTTY then
                                set selected of targetTab to true
                                set miniaturized of targetWindow to false
                                set index of targetWindow to 1
                                activate
                                return "opened"
                            end if
                        end repeat
                    end repeat
                end tell
            end timeout
            return "missing"
        end run
        """
}
