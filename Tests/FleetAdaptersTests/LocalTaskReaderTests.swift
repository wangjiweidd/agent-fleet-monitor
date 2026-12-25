import XCTest
import SQLite3
@testable import FleetAdapters
import FleetCore

final class LocalTaskReaderTests: XCTestCase {
    private func database(_ path: URL, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }
    func testCodexLatestTurnAndStaleExecution() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try database(root.appendingPathComponent(".codex/state_5.sqlite"), """
            CREATE TABLE threads(id TEXT,name TEXT,title TEXT,cwd TEXT,updated_at INTEGER,archived INTEGER,thread_source TEXT);
            INSERT INTO threads VALUES('a','','First','/project',1000,0,'user'),('b','Named','Old','/project',1000,0,NULL),('hidden','','Hidden','/hidden',1000,1,'user'),
              ('scheduled','','Renamed scheduled task','/project',1000,0,'automation'),
              ('legacy','New name','Automation: periodic job','/project',1000,0,NULL),
              ('named','Automation: renamed job','Original','/project',1000,0,'user'),
              ('manual','','Explain automation','/project',1000,0,'user');
            """)
        try database(root.appendingPathComponent(".codex/thread_history_1.sqlite"), """
            CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER);
            CREATE TABLE thread_items(thread_id TEXT,turn_id TEXT,completed_at_ms INTEGER,started_at_ms INTEGER,created_at_ms INTEGER);
            INSERT INTO thread_turns VALUES('a','1','completed',500,700),('a','2','inProgress',900,NULL),('b','3','inProgress',10,NULL);
            INSERT INTO thread_items VALUES('a','2',NULL,NULL,999000);
            """)
        let tasks = try LocalTaskReader.codex(home: root, now: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(tasks.count,3)
        XCTAssertEqual(tasks.first { $0.id == "codex:a" }?.state,.running)
        XCTAssertEqual(tasks.first { $0.id == "codex:b" }?.state,.unknown)
        XCTAssertEqual(tasks.first { $0.id == "codex:b" }?.title,"Named")
        let later = try LocalTaskReader.codex(home: root, now: Date(timeIntervalSince1970: 1200))
        XCTAssertEqual(later.first { $0.id == "codex:a" }?.state,.unknown)
    }
    func testClaudeMetadataNeverClaimsRunningAndHookPreservesTitle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let metadata = root.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let events = root.appendingPathComponent("Library/Application Support/AgentFleetMonitor/task-events/claude")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{\"sessionId\":\"desktop\",\"cliSessionId\":\"cli\",\"cwd\":\"/real-project\",\"title\":\"Readable title\",\"lastActivityAt\":1000000}".utf8).write(to: metadata.appendingPathComponent("session.json"))
        XCTAssertEqual(try LocalTaskReader.claude(home: root).first?.state,.unknown)
        try Data("{\"session_id\":\"cli\",\"cwd\":\"/real-project\",\"state\":\"completed\",\"updated_at\":1000,\"runner_pid\":0}".utf8).write(to: events.appendingPathComponent("event.json"))
        let tasks = try LocalTaskReader.claude(home: root)
        XCTAssertEqual(tasks.count,1)
        XCTAssertEqual(tasks.first?.title,"Readable title")
        XCTAssertEqual(tasks.first?.desktopSessionID,"desktop")
        XCTAssertEqual(tasks.first?.state,.completed)
        try Data("{\"session_id\":\"cli\",\"cwd\":\"/real-project\",\"state\":\"running\",\"updated_at\":1000,\"runner_pid\":0}".utf8).write(to: events.appendingPathComponent("event.json"))
        XCTAssertEqual(try LocalTaskReader.claude(home: root).first?.state,.unknown)
    }
    func testCayUsesIndependentDirectoryAndIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(try LocalTaskReader.cay(home: root).count, 0)
        for (directory, title) in [(".codex", "Desktop"), (".codex-cay", "Terminal")] {
            let folder = root.appendingPathComponent(directory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try database(folder.appendingPathComponent("state_5.sqlite"), "CREATE TABLE threads(id TEXT,name TEXT,title TEXT,cwd TEXT,updated_at INTEGER,archived INTEGER); INSERT INTO threads VALUES('same','','\(title)','/project',1000,0);")
            try database(folder.appendingPathComponent("thread_history_1.sqlite"), "CREATE TABLE thread_turns(thread_id TEXT,turn_id TEXT,status TEXT,started_at INTEGER,completed_at INTEGER); CREATE TABLE thread_items(thread_id TEXT,turn_id TEXT,completed_at_ms INTEGER,started_at_ms INTEGER,created_at_ms INTEGER,item_type TEXT); INSERT INTO thread_turns VALUES('same','turn','inProgress',990,NULL); INSERT INTO thread_items VALUES('same','turn',NULL,999000,999000,'commandExecution');")
        }
        let now = Date(timeIntervalSince1970: 1000)
        let codex = try LocalTaskReader.codex(home: root, now: now)
        let cay = try LocalTaskReader.cay(home: root, now: now)
        XCTAssertEqual(codex.first?.id, "codex:same")
        XCTAssertEqual(cay.first?.id, "cay:same")
        XCTAssertEqual(cay.first?.title, "Terminal")
        XCTAssertEqual(cay.first?.state, .running)
        XCTAssertEqual(cay.first?.sourceDisplayName, "cay")
        XCTAssertEqual(cay.first?.activity, "执行命令")
    }

    func testClaudeCLIProcessesIncrementalRecordsAndInterruption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = root.appendingPathComponent(".claude/sessions")
        let project = root.appendingPathComponent(".claude/projects/shared")
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let first = UUID().uuidString, second = UUID().uuidString
        let start = Date(timeIntervalSince1970: 1_000_000)
        let now = start.addingTimeInterval(60)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let processes = [LocalAgentProcess(pid: 1001, tty: "ttys000", startedAt: start, executable: "/bin/claude"),
                         LocalAgentProcess(pid: 1002, tty: "ttys002", startedAt: start, executable: "/bin/claude")]
        for (pid, sid, status) in [(1001, first, "busy"), (1002, second, "idle")] {
            let metadata: [String: Any] = ["pid": pid, "sessionId": sid, "cwd": "/same-project", "name": "derived-root", "nameSource": "derived", "procStart": formatter.string(from: start), "status": status, "updatedAt": now.timeIntervalSince1970 * 1000]
            try JSONSerialization.data(withJSONObject: metadata).write(to: registry.appendingPathComponent("\(pid).json"))
            let prompt: [String: Any] = ["type": "user", "cwd": "/real-project", "message": ["content": "Task \(pid) sk-PRIVATE"]]
            try (JSONSerialization.data(withJSONObject: prompt) + Data("\n".utf8)).write(to: project.appendingPathComponent(sid + ".jsonl"))
        }
        // Peer keys and malformed registry records are never task sources.
        try Data("PRIVATE".utf8).write(to: registry.appendingPathComponent("1001.key"))
        try Data("malformed".utf8).write(to: registry.appendingPathComponent("999.json"))
        let tasks = try ClaudeCLITaskReader.read(home: root, now: now, processes: processes)
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(tasks.first { $0.runnerPID == 1001 }?.state, .running)
        XCTAssertEqual(tasks.first { $0.runnerPID == 1002 }?.state, .waitingInput)
        XCTAssertEqual(tasks.first { $0.runnerPID == 1001 }?.terminalTTY, "ttys000")
        XCTAssertEqual(tasks.first { $0.runnerPID == 1002 }?.terminalTTY, "ttys002")
        XCTAssertEqual(tasks.first { $0.runnerPID == 1001 }?.terminalDisplayName, "终端 1")
        XCTAssertEqual(tasks.first { $0.runnerPID == 1002 }?.terminalDisplayName, "终端 3")
        XCTAssertEqual(tasks.first?.projectPath, "/real-project")
        XCTAssertEqual(tasks.allSatisfy { !$0.title.contains("PRIVATE") }, true)
        let transcript = project.appendingPathComponent(first + ".jsonl")
        let file = try FileHandle(forWritingTo: transcript); try file.seekToEnd()
        let response = try JSONSerialization.data(withJSONObject: ["type": "assistant", "message": ["content": [["type": "text", "text": "正在核查旧文档"]], "stop_reason": "tool_use"]])
        try file.write(contentsOf: response)
        XCTAssertEqual(try ClaudeCLITaskReader.read(home: root, now: now, processes: processes).first { $0.runnerPID == 1001 }?.activity, nil)
        try file.write(contentsOf: Data("\n".utf8))
        // Huge API blobs are discarded without losing the next complete record.
        try file.write(contentsOf: Data((String(repeating: "x", count: 200_000) + "\n").utf8))
        try file.close()
        XCTAssertEqual(try ClaudeCLITaskReader.read(home: root, now: now, processes: processes).first { $0.runnerPID == 1001 }?.activity, "正在核查旧文档")
        let checkpoints = root.appendingPathComponent(".claude/checkpoints")
        try FileManager.default.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        try Data("# 任务摘要\n\n任务目标\n恢复改版作品集视频\n\n未完成项\n待验证\n".utf8).write(to: checkpoints.appendingPathComponent(first + ".summary.md"))
        XCTAssertEqual(try ClaudeCLITaskReader.read(home: root, now: now, processes: processes).first { $0.runnerPID == 1001 }?.title, "任务：恢复改版作品集视频")
        let reused = LocalAgentProcess(pid: 1001, tty: "ttys003", startedAt: start.addingTimeInterval(100), executable: "/bin/claude")
        let ended = try ClaudeCLITaskReader.read(home: root, now: now.addingTimeInterval(2), processes: [reused])
        XCTAssertEqual(ended.first { $0.runnerPID == 1001 }?.state, .interrupted)
        XCTAssertEqual(ended.first { $0.runnerPID == 1002 }?.state, .idle)
        XCTAssertEqual(ended.first { $0.runnerPID == 1001 }?.terminalTTY, "ttys000")
        // Optional display fields preserve old cache decoding.
        let legacy = Data("{\"id\":\"old\",\"provider\":\"codex\",\"title\":\"Old\",\"projectPath\":\"/project\",\"state\":\"running\",\"updatedAt\":0,\"source\":\"codex-local-turns\"}".utf8)
        XCTAssertEqual(try JSONDecoder().decode(AgentTaskRecord.self, from: legacy).activity, nil)
    }
    func testForeignHooksNeverBecomeClaudeTasks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let events = root.appendingPathComponent("Library/Application Support/AgentFleetMonitor/task-events/claude")
        let foreign = root.appendingPathComponent(".local/share/opencode")
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        try database(foreign.appendingPathComponent("opencode.db"), "CREATE TABLE session(id TEXT); INSERT INTO session VALUES('foreign');")
        for (session, pid, source) in [("foreign", 123, "claude"), ("unverified", 0, ""), ("actual-cli", 0, "claude")] {
            let data: [String: Any] = ["session_id": session, "cwd": "/same-project", "state": "completed", "updated_at": 1000, "runner_pid": pid, "source_app": source, "title": "CLI title"]
            try JSONSerialization.data(withJSONObject: data).write(to: events.appendingPathComponent(session + ".json"))
        }
        let tasks = try LocalTaskReader.claude(home: root)
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, "claude:actual-cli")
        XCTAssertEqual(tasks.first?.title, "CLI title")
    }

    func testWorkBuddyAccountAutomationAndStateSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseRoot = root.appendingPathComponent(".workbuddy")
        let authRoot = root.appendingPathComponent("Library/Application Support/CodeBuddyExtension/Data/Public/auth")
        try FileManager.default.createDirectory(at: databaseRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: authRoot, withIntermediateDirectories: true)
        try Data("{\"account\":{\"uid\":\"current\"}}".utf8).write(to: authRoot.appendingPathComponent("workbuddy-desktop.info"))
        try database(databaseRoot.appendingPathComponent("workbuddy.db"), """
            CREATE TABLE sessions(id TEXT,title TEXT,custom_title TEXT,cwd TEXT,status TEXT,last_activity_at INTEGER,updated_at INTEGER,user_id TEXT,deleted_at INTEGER,is_background_automation INTEGER);
            INSERT INTO sessions VALUES
            ('working','Original','Shown title','/project','working',1999999000,1999999000,'current',NULL,0),
            ('approval','Approval','','/project','waiting_permission',1999999000,1999999000,'current',-1,0),
            ('question','Question',NULL,'/project','waiting_question',1999999000,1999999000,'current',NULL,0),
            ('done','Done',NULL,'/project','completed',1999999000,1999999000,'current',NULL,0),
            ('error','Error',NULL,'/project','error',1999999000,1999999000,'current',NULL,0),
            ('cancelled','Cancelled',NULL,'/project','cancelled',1999999000,1999999000,'current',NULL,0),
            ('stale','Stale',NULL,'/project','working',1999000000,1999000000,'current',NULL,0),
            ('old','Old',NULL,'/project','completed',1,1,'current',NULL,0),
            ('automation','Scheduled',NULL,'/project','working',1999999000,1999999000,'current',NULL,1),
            ('other','Other account',NULL,'/project','working',1999999000,1999999000,'other',NULL,0),
            ('deleted','Deleted',NULL,'/project','completed',1999999000,1999999000,'current',100,0),
            ('archived','Archived',NULL,'/project','archived',1999999000,1999999000,'current',NULL,0);
            """)
        let tasks = try LocalTaskReader.workBuddy(home: root, now: Date(timeIntervalSince1970: 2000000))
        XCTAssertEqual(tasks.count, 7)
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        XCTAssertEqual(byID["workbuddy:working"]?.state, .running)
        XCTAssertEqual(byID["workbuddy:working"]?.title, "Shown title")
        XCTAssertEqual(byID["workbuddy:approval"]?.state, .waitingApproval)
        XCTAssertEqual(byID["workbuddy:question"]?.state, .waitingInput)
        XCTAssertEqual(byID["workbuddy:done"]?.state, .completed)
        XCTAssertEqual(byID["workbuddy:error"]?.state, .failed)
        XCTAssertEqual(byID["workbuddy:cancelled"]?.state, .interrupted)
        XCTAssertEqual(byID["workbuddy:stale"]?.state, .unknown)
    }

    func testCurrentTaskSelectionPersistsUntilDismissed() {
        let now = Date(timeIntervalSince1970: 1000)
        var task = AgentTaskRecord(id: "test", provider: .codex, title: "Stopped session", projectPath: "/project", state: .unknown, updatedAt: now, source: "test")
        XCTAssertEqual(task.isCurrent(at: now), false)
        task.state = .idle; XCTAssertEqual(task.isCurrent(at: now), false)
        task.state = .running; XCTAssertEqual(task.isCurrent(at: now), true)
        task.state = .waitingApproval; XCTAssertEqual(task.isCurrent(at: now), true)
        task.state = .waitingInput; XCTAssertEqual(task.isCurrent(at: now), true)
        for state in [AgentTaskState.completed, .failed, .interrupted] {
            task.state = state
            XCTAssertEqual(task.isCurrent(at: now.addingTimeInterval(3600)), true)
            XCTAssertEqual(task.isCurrent(at: now.addingTimeInterval(7 * 86400)), true)
        }
        task.state = .completed
        var selection = TaskListSelection()
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 1)
        task.state = .unknown
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 1)
        selection.dismiss(task)
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 0)
        task.state = .completed
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 0)
        selection = try! JSONDecoder().decode(TaskListSelection.self, from: JSONEncoder().encode(selection))
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 0)
        task.updatedAt = now.addingTimeInterval(1)
        task.state = .running
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 1)
        selection.update([task], now: now.addingTimeInterval(14 * 86400 + 1))
        XCTAssertEqual(selection.records.count, 1)
        selection.update([task], now: now.addingTimeInterval(14 * 86400 + 2))
        XCTAssertEqual(selection.records.count, 0)
        selection.update([task], now: now.addingTimeInterval(15 * 86400))
        XCTAssertEqual(selection.records.count, 0)
        task.updatedAt = now.addingTimeInterval(15 * 86400)
        selection.update([task], now: task.updatedAt)
        XCTAssertEqual(selection.records.count, 1)
    }

    func testDismissedTaskCanBeRestored() {
        let now = Date(timeIntervalSince1970: 1000)
        let task = AgentTaskRecord(id: "undo", provider: .codex, title: "Cleared session",
                                   projectPath: "/project", state: .completed, updatedAt: now, source: "test")
        var selection = TaskListSelection()
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 1)
        selection.dismiss(task)
        XCTAssertEqual(selection.records.count, 0)
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 0)
        selection.restore(task)
        XCTAssertEqual(selection.records[task.id]?.title, "Cleared session")
        selection.update([task], now: now)
        XCTAssertEqual(selection.records.count, 1)
    }

}
