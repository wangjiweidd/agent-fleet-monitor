import Darwin
import Foundation
import FleetCore
import SQLite3

/// Reads only session metadata; never writes to the source apps or loads a thread.
public enum LocalTaskReader {
    public static func codex(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) throws -> [AgentTaskRecord] {
        try codexDirectory(home.appendingPathComponent(".codex"), now: now, source: "codex-local-turns", prefix: "codex:")
    }

    public static func cay(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) throws -> [AgentTaskRecord] {
        let directory = home.appendingPathComponent(".codex-cay")
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try codexDirectory(directory, now: now, source: "codex-cay-local-turns", prefix: "cay:")
    }

    private static func codexDirectory(_ directory: URL, now: Date, source: String, prefix: String) throws -> [AgentTaskRecord] {
        let state = directory.appendingPathComponent("state_5.sqlite")
        let history = directory.appendingPathComponent("thread_history_1.sqlite")
        let db = try ReadOnlyTaskDB(state.path)
        let columns = try db.rows("PRAGMA table_info(threads)").map { $0[1] }
        // Use the structured source first; raw title also identifies legacy/renamed automations.
        let sourceFilter = columns.contains("thread_source") ? "AND COALESCE(thread_source,'') != 'automation'" : ""
        let threads = try db.rows("""
            SELECT id, COALESCE(NULLIF(name,''), title), cwd, updated_at FROM threads
            WHERE archived=0 \(sourceFilter)
              AND LOWER(LTRIM(COALESCE(title,''))) NOT LIKE 'automation:%'
              AND LOWER(LTRIM(COALESCE(name,''))) NOT LIKE 'automation:%'
            ORDER BY updated_at DESC LIMIT 150
            """)
        guard !threads.isEmpty else { return [] }
        let threadIDs = threads.map { "'" + $0[0].replacingOccurrences(of: "'", with: "''") + "'" }.joined(separator: ",")
        let turns = try ReadOnlyTaskDB(history.path)
        let itemColumns = try turns.rows("PRAGMA table_info(thread_items)").map { $0[1] }
        let latestType = itemColumns.contains("item_type") ? "(SELECT i.item_type FROM thread_items i WHERE i.thread_id=t.thread_id AND i.turn_id=t.turn_id ORDER BY COALESCE(i.completed_at_ms,i.started_at_ms,i.created_at_ms) DESC,i.rowid DESC LIMIT 1)" : "''"
        // One latest turn per thread. Activity includes streaming items, not just thread recency.
        let rows = try turns.rows("""
            SELECT t.thread_id,t.status,t.started_at,t.completed_at,
              (SELECT MAX(COALESCE(i.completed_at_ms,i.started_at_ms,i.created_at_ms)) FROM thread_items i WHERE i.thread_id=t.thread_id AND i.turn_id=t.turn_id),
              \(latestType)
            FROM thread_turns t WHERE t.thread_id IN (\(threadIDs)) AND t.rowid IN
              (SELECT t2.rowid FROM thread_turns t2 WHERE t2.thread_id=t.thread_id ORDER BY t2.started_at DESC,t2.rowid DESC LIMIT 1)
            ORDER BY t.started_at DESC LIMIT 300
            """)
        let byID = Dictionary(rows.map { ($0[0], $0) }, uniquingKeysWith: { a, _ in a })
        return threads.map { row in
            let turn = byID[row[0]]
            let date = Date(timeIntervalSince1970: max(Double(turn?[3] ?? "") ?? 0,
                max((Double(turn?[4] ?? "") ?? 0) / 1000, Double(turn?[2] ?? row[3]) ?? 0)))
            let status = turn?[1] ?? ""
            let taskState: AgentTaskState
            switch status {
            case "inProgress": taskState = now.timeIntervalSince(date) <= 120 ? .running : .unknown
            case "completed": taskState = .completed
            case "failed": taskState = .failed
            case "interrupted": taskState = .interrupted
            default: taskState = .unknown
            }
            let activity = ["commandExecution": "执行命令", "fileChange": "修改文件", "mcpToolCall": "调用工具", "webSearch": "检索资料", "reasoning": "分析任务", "agentMessage": "回复已更新", "plan": "更新计划"][turn?[5] ?? ""]
            return AgentTaskRecord(id: prefix + row[0], provider: .codex,
                title: row[1].isEmpty ? "未命名会话" : row[1], projectPath: row[2], state: taskState,
                updatedAt: date, source: source, activity: activity)
        }
    }

    public static func workBuddy(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) throws -> [AgentTaskRecord] {
        let db = try ReadOnlyTaskDB(home.appendingPathComponent(".workbuddy/workbuddy.db").path)
        let authFile = home.appendingPathComponent("Library/Application Support/CodeBuddyExtension/Data/Public/auth/workbuddy-desktop.info")
        guard let data = try? Data(contentsOf: authFile), data.count < 1_000_000,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["account"] as? [String: Any] else { throw TaskReadError.unavailable }
        // Only the account ID is inspected; access/refresh credentials are never used.
        let uid = (account["uid"] as? String) ?? (account["uid"] as? NSNumber)?.stringValue
        guard let uid, !uid.isEmpty else { throw TaskReadError.unavailable }
        let escapedUID = uid.replacingOccurrences(of: "'", with: "''")
        let cutoff = Int64(now.addingTimeInterval(-14 * 86400).timeIntervalSince1970 * 1000)
        let rows = try db.rows("""
            SELECT id, COALESCE(NULLIF(custom_title,''),NULLIF(title,''),'未命名会话'),
                   COALESCE(cwd,''), COALESCE(status,''), COALESCE(last_activity_at,updated_at)
            FROM sessions WHERE user_id='\(escapedUID)'
              AND (deleted_at IS NULL OR deleted_at=-1) AND COALESCE(status,'')!='archived'
              AND COALESCE(is_background_automation,0)=0
              AND COALESCE(last_activity_at,updated_at)>=\(cutoff)
            ORDER BY COALESCE(last_activity_at,updated_at) DESC LIMIT 150
            """)
        return rows.map { row in
            let date = Date(timeIntervalSince1970: (Double(row[4]) ?? 0) / 1000)
            var state: AgentTaskState
            switch row[3] {
            case "working", "streaming", "planning": state = .running
            case "waiting_permission": state = .waitingApproval
            case "waiting_question", "paused": state = .waitingInput
            case "completed": state = .completed
            case "error", "failed": state = .failed
            case "interrupted", "cancelled", "terminated": state = .interrupted
            case "idle": state = .idle
            default: state = .unknown
            }
            if state == .running && now.timeIntervalSince(date) > 120 { state = .unknown }
            return AgentTaskRecord(id: "workbuddy:" + row[0], provider: .workBuddy,
                title: row[1], projectPath: row[2], state: state, updatedAt: date, source: "workbuddy-local-sessions")
        }
    }

    public static func claude(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) throws -> [AgentTaskRecord] {
        let metadataRoot = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let eventRoot = home.appendingPathComponent("Library/Application Support/AgentFleetMonitor/task-events/claude")
        var records: [String: AgentTaskRecord] = [:]
        if let files = FileManager.default.enumerator(at: metadataRoot, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file), data.count < 1_000_000,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let session = obj["cliSessionId"] as? String ?? obj["sessionId"] as? String,
                      let cwd = obj["cwd"] as? String, obj["isArchived"] as? Bool != true else { continue }
                let timestamp = (obj["lastActivityAt"] as? NSNumber)?.doubleValue ?? 0
                records[session] = AgentTaskRecord(id: "claude:" + session, provider: .claude,
                    title: obj["title"] as? String ?? "Claude Code 会话", projectPath: cwd, state: .unknown,
                    updatedAt: Date(timeIntervalSince1970: timestamp > 1e12 ? timestamp / 1000 : timestamp), source: "claude-session-metadata", desktopSessionID: obj["sessionId"] as? String)
            }
        }
        if FileManager.default.fileExists(atPath: eventRoot.path) {
            // Some Claude-compatible clients invoke shared hooks. Their sessions are not Claude tasks.
            let foreignDB = home.appendingPathComponent(".local/share/opencode/opencode.db")
            let foreignSessions = Set((try? ReadOnlyTaskDB(foreignDB.path).rows("SELECT id FROM session"))?.map { $0[0] } ?? [])
            for file in try FileManager.default.contentsOfDirectory(at: eventRoot, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file), data.count < 16_384,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let session = obj["session_id"] as? String, let cwd = obj["cwd"] as? String,
                      let raw = obj["state"] as? String, var state = AgentTaskState(rawValue: raw),
                      let timestamp = obj["updated_at"] as? Double else { continue }
                guard !foreignSessions.contains(session) else { continue }
                let old = records[session]
                let date = Date(timeIntervalSince1970: timestamp)
                let pid = (obj["runner_pid"] as? NSNumber)?.int32Value ?? 0
                // Old unassociated records with no detected Claude process have no verified source.
                guard old != nil || obj["source_app"] as? String == "claude" || pid > 1 else { continue }
                if state.isActive && (pid <= 1 || (kill(pid, 0) != 0 && errno != EPERM) || now.timeIntervalSince(date) > 86_400) { state = .unknown }
                records[session] = AgentTaskRecord(id: "claude:" + session, provider: .claude,
                    title: old?.title ?? obj["title"] as? String ?? "Claude Code 会话", projectPath: cwd,
                    state: state, updatedAt: date, source: "claude-hooks", desktopSessionID: old?.desktopSessionID)
            }
        } else if !FileManager.default.fileExists(atPath: metadataRoot.path) {
            throw TaskReadError.unavailable
        }
        return Array(records.values).sorted { $0.updatedAt > $1.updatedAt }.prefix(150).map { $0 }
    }
}

public enum TaskReadError: Error { case unavailable, schema, query }
private final class ReadOnlyTaskDB {
    var handle: OpaquePointer?
    init(_ path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }; handle = nil; throw TaskReadError.unavailable
        }
        sqlite3_busy_timeout(handle, 250)
    }
    deinit { sqlite3_close(handle) }
    func rows(_ sql: String) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw TaskReadError.schema }
        defer { sqlite3_finalize(statement) }
        var rows: [[String]] = []
        var rc = sqlite3_step(statement)
        while rc == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map {
                sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? ""
            })
            rc = sqlite3_step(statement)
        }
        guard rc == SQLITE_DONE else { throw TaskReadError.query }
        return rows
    }
}
