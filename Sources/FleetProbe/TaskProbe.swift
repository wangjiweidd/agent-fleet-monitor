import Foundation
import SQLite3

/// M2 Phase 0 探针：探测各 App 任务状态数据源。
/// 只读：打印表名/行数/列名与文件元数据，不打印任何单元格内容与凭证。
/// 用法：swift run fleet-probe tasks
enum TaskProbe {
    static func run() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        print("=== codex: queue_1.sqlite ===")
        dumpSQLiteSchema(at: home.appendingPathComponent(".codex/queue_1.sqlite").path)
        print("=== codex: state_5.sqlite ===")
        let state5Path = home.appendingPathComponent(".codex/state_5.sqlite").path
        dumpDbFileMeta(at: state5Path)
        dumpDiskFree()
        dumpSQLiteSchema(at: state5Path)
        print("=== codex: session_index.jsonl (newest 3) ===")
        dumpSessionIndex(at: home.appendingPathComponent(".codex/session_index.jsonl").path)
        print("=== codex: thread-writer-locks ===")
        dumpLocks(at: home.appendingPathComponent(".codex/thread-writer-locks").path)
        print("=== grok-bot: desktop-status.json ===")
        dumpTextFile(at: home.appendingPathComponent("Library/Application Support/Grok Bot/desktop-status.json").path, maxChars: 500)
        print("=== codex: thread_spawn_edges.status distinct ===")
        dumpDistinctValues(dbPath: home.appendingPathComponent(".codex/state_5.sqlite").path,
                           table: "thread_spawn_edges", column: "status")
        print("=== codex: newest 3 threads ===")
        dumpNewestThreads(dbPath: home.appendingPathComponent(".codex/state_5.sqlite").path)
        print("=== codex: spawn_edges by status ===")
        dumpSpawnEdgeStats(dbPath: home.appendingPathComponent(".codex/state_5.sqlite").path)
    }

    /// 打印 db/-wal/-shm 的大小、权限、属主与修改时间（诊断用，不读内容）
    static func dumpDbFileMeta(at path: String) {
        let fm = FileManager.default
        let fmt = ISO8601DateFormatter()
        for suffix in ["", "-wal", "-shm"] {
            let p = path + suffix
            let label = suffix.isEmpty ? "(db)" : suffix
            guard let attrs = try? fm.attributesOfItem(atPath: p) else {
                print("  file \(label): [missing]")
                continue
            }
            let size = attrs[.size] as? Int ?? -1
            let mtime = (attrs[.modificationDate] as? Date).map { fmt.string(from: $0) } ?? "?"
            var extra = ""
            if suffix.isEmpty {
                let perms = attrs[.posixPermissions] as? Int ?? -1
                let owner = attrs[.ownerAccountName] as? String ?? "?"
                extra = " perms=\(String(perms, radix: 8)) owner=\(owner)"
            }
            print("  file \(label): size=\(size) mtime=\(mtime)\(extra)")
        }
    }

    /// 磁盘剩余空间（诊断 CANTOPEN 是否与磁盘满有关）
    static func dumpDiskFree() {
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let free = attrs[.systemFreeSize] as? Int {
            print("  disk free: \(free / 1024 / 1024) MB")
        } else {
            print("  disk free: [unknown]")
        }
    }

    // MARK: - sqlite（只读：表名、行数、列名，不读单元格内容）

    /// 只读打开 + 3 秒锁等待（Codex App 写库时撞锁就等，不硬失败）；失败时打印 sqlite 错误码
    static func openReadOnly(_ path: String) -> OpaquePointer? {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            if let d = db { sqlite3_close(d) }
            print("  [open failed] \(path): \(String(cString: sqlite3_errstr(rc)))")
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    static func dumpSQLiteSchema(at path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            print("  [missing] \(path)")
            return
        }
        guard let db = openReadOnly(path) else { return } // openReadOnly 已打印错误
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let listSQL = "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        guard sqlite3_prepare_v2(db, listSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = sqlite3_errmsg(db).map { String(cString: $0) } ?? "unknown"
            print("  [prepare failed] \(msg)")
            return
        }
        defer { sqlite3_finalize(stmt) }

        var tables: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) { tables.append(String(cString: c)) }
        }
        if tables.isEmpty { print("  (no tables)") }
        for t in tables {
            let safe = t.replacingOccurrences(of: "\"", with: "")
            print("  TABLE \(safe) rows=\(rowCount(db: db, table: safe))")
            print("    cols: \(columnNames(db: db, table: safe).joined(separator: ", "))")
        }
    }

    private static func rowCount(db: OpaquePointer, table: String) -> Int {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \"\(table)\"", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private static func columnNames(db: OpaquePointer, table: String) -> [String] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT * FROM \"\(table)\" LIMIT 0", -1, &stmt, nil) == SQLITE_OK else { return [] }
        let n = sqlite3_column_count(stmt)
        return (0..<n).compactMap { i in
            sqlite3_column_name(stmt, i).map { String(cString: $0) }
        }
    }

    // MARK: - session_index.jsonl（只取最近 3 条的 id/时间/截断标题）

    static func dumpSessionIndex(at path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("  [read failed] \(path)")
            return
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        print("  total_lines=\(lines.count)")
        for line in lines.suffix(3) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                print("  [parse failed]")
                continue
            }
            let id = (obj["id"] as? String ?? "?").prefix(8)
            let name = (obj["thread_name"] as? String ?? "").prefix(60)
            let updated = obj["updated_at"] as? String ?? "?"
            print("  - id=\(id) updated_at=\(updated) name=\(name)")
        }
    }

    // MARK: - 锁文件 / 小文本

    static func dumpLocks(at path: String) {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            print("  [read failed] \(path)")
            return
        }
        if items.isEmpty { print("  (empty)") }
        let fmt = ISO8601DateFormatter()
        for name in items.sorted() {
            let full = (path as NSString).appendingPathComponent(name)
            let mtime = (try? FileManager.default.attributesOfItem(atPath: full)[.modificationDate] as? Date)
                .map { fmt.string(from: $0) } ?? "?"
            print("  - \(name) mtime=\(mtime)")
        }
    }

    static func dumpTextFile(at path: String, maxChars: Int) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("  [read failed] \(path)")
            return
        }
        print("  " + text.prefix(maxChars))
    }

    // MARK: - 状态枚举值（仅 DISTINCT 元数据）/ 最新线程（仅标题元数据）

    static func dumpDistinctValues(dbPath: String, table: String, column: String) {
        guard let db = openReadOnly(dbPath) else {
            print("  [open failed] \(dbPath)")
            return
        }
        defer { sqlite3_close(db) }
        let safeT = table.replacingOccurrences(of: "\"", with: "")
        let safeC = column.replacingOccurrences(of: "\"", with: "")
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT \"\(safeC)\" FROM \"\(safeT)\"", -1, &stmt, nil) == SQLITE_OK else {
            print("  [prepare failed]")
            return
        }
        var values: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) { values.append(String(cString: c)) }
            else { values.append("<null>") }
        }
        print("  distinct \(safeC): \(values.joined(separator: ", "))")
    }

    static func dumpNewestThreads(dbPath: String) {
        guard let db = openReadOnly(dbPath) else {
            print("  [open failed] \(dbPath)")
            return
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT id, title, updated_at, archived FROM threads ORDER BY recency_at_ms DESC LIMIT 3"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            print("  [prepare failed]")
            return
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_text(stmt, 0).map { String(cString: $0).prefix(8) } ?? "?"
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0).prefix(40) } ?? ""
            let updated = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "?"
            let archived = sqlite3_column_int(stmt, 3)
            print("  - id=\(id) updated_at=\(updated) archived=\(archived) title=\(title)")
        }
    }

    /// open/closed 是否可信：各状态的数量 + 子任务的最新更新时间（unix 秒）
    static func dumpSpawnEdgeStats(dbPath: String) {
        guard let db = openReadOnly(dbPath) else {
            print("  [open failed] \(dbPath)")
            return
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            SELECT e.status, COUNT(*), MAX(t.updated_at)
            FROM thread_spawn_edges e
            LEFT JOIN threads t ON t.id = e.child_thread_id
            GROUP BY e.status
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            print("  [prepare failed]")
            return
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let status = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "?"
            let count = sqlite3_column_int(stmt, 1)
            let newest = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? "null" : String(sqlite3_column_int64(stmt, 2))
            print("  - status=\(status) count=\(count) newest_child_updated_at=\(newest)")
        }
    }
}
