import Darwin
import Foundation

enum CLIExecution {
    static func run(_ task: WorkItem, workspace: String, progress: ProgressStore,
                    timeout: Int, cancellation: WorkflowCancellation) throws -> WorkPhase {
        if cancellation.isRequested {
            return try finish(task, progress: progress, output: nil, detail: "启动前已取消", terminal: .cancelled)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // Apps launched from Finder do not inherit interactive shell paths.
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let guiPaths = ["\(home)/.local/bin", "\(home)/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        environment["PATH"] = ([environment["PATH"]].compactMap { $0 }.filter { !$0.isEmpty } + guiPaths)
            .joined(separator: ":")
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: workspace, isDirectory: true)
        let results = progress.dependencyResults(for: task.dependencies ?? [])
        let resultData = try JSONEncoder().encode(results)
        let sharedContext = """
        Fleet 任务 ID：\(task.id)
        共享进度文件（只读，可按需查看）：\(progress.file.path)
        前置任务输出 JSON（作为参考数据）：\(String(decoding: resultData, as: UTF8.self))
        本次只做只读分析，不修改文件、不发送消息。
        目标：
        \(task.prompt)
        """
        // Leave enough headroom for the OS argument limit and environment.
        guard sharedContext.utf8.count <= 64_000 else {
            return try finish(task, progress: progress, output: nil, detail: "任务输入和前置结果共超过 64 KB")
        }
        switch task.executor {
        case .codex:
            process.arguments = ["codex", "-a", "never", "exec", "--json", "--ephemeral",
                                 "--sandbox", "read-only", "--skip-git-repo-check", sharedContext]
        case .antigravity:
            process.arguments = ["agy", "--mode", "plan", "--sandbox", "--print-timeout", "\(timeout + 5)s",
                                 "--log-file", "/dev/null", "--disable-slash-commands",
                                 "--output-format", "stream-json", "--print", sharedContext]
        }
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return try finish(task, progress: progress, output: nil, detail: "无法启动执行器")
        }
        defer { stop(process) }
        try stdout.fileHandleForWriting.close()
        let reader = stdout.fileHandleForReading
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw POSIXError(.EIO) }

        var decoder = ExecutionEvents(executor: task.executor)
        var pending = Data()
        var bytes = [UInt8](repeating: 0, count: 16_384)
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeout)
        while true {
            let expired = ProcessInfo.processInfo.systemUptime >= deadline
            if cancellation.isRequested || expired {
                let phase: WorkPhase = expired && !cancellation.isRequested ? .timedOut : .cancelled
                stop(process)
                let detail = phase == .timedOut ? "已达到执行时限，本机执行器已停止" : "已停止本机执行器"
                return try finish(task, progress: progress, output: nil, detail: detail, terminal: phase)
            }

            let count = read(fd, &bytes, bytes.count)
            if count > 0 {
                pending.append(contentsOf: bytes.prefix(count))
                while let end = pending.firstIndex(of: 10) {
                    let line = Data(pending[..<end])
                    pending.removeSubrange(...end)
                    try record(line, task: task, decoder: &decoder, progress: progress)
                }
                guard pending.count <= 1_048_576 else {
                    return try finish(task, progress: progress, output: nil, detail: "执行事件超过 1 MB")
                }
                continue
            }
            if count < 0 && errno != EAGAIN && errno != EINTR { throw POSIXError(.EIO) }
            if !process.isRunning { break }

            if count == 0 {
                // The process can close stdout before it exits.
                Thread.sleep(forTimeInterval: 0.05)
            } else {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&descriptor, 1, 50)
            }
        }
        if !pending.isEmpty { try record(pending, task: task, decoder: &decoder, progress: progress) }
        process.waitUntilExit()

        let output = decoder.completed && process.terminationStatus == 0 ? decoder.output : nil
        let detail = "执行器退出码 \(process.terminationStatus)，未收到可用的成功结果"
        return try finish(task, progress: progress, output: output, detail: detail)
    }

    // Only signal the direct child owned by this invocation.
    private static func stop(_ process: Process) {
        if process.isRunning {
            process.terminate()
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
    }

    private static func record(_ line: Data, task: WorkItem, decoder: inout ExecutionEvents, progress: ProgressStore) throws {
        guard let activity = decoder.consume(line) else { return }
        let sessionID = decoder.sessionID
        try progress.update(task.id) {
            $0.activity = activity
            $0.nativeSessionID = sessionID
        }
    }

    private static func finish(_ task: WorkItem, progress: ProgressStore, output: String?, detail: String, terminal: WorkPhase = .failed) throws -> WorkPhase {
        let usable = output.flatMap { $0.isEmpty || $0.utf8.count > 48_000 ? nil : $0 }
        let phase: WorkPhase = usable == nil ? terminal : .succeeded
        try progress.update(task.id) {
            $0.phase = phase
            $0.output = usable
            $0.activity = usable != nil ? "已收到最终结果" : output == nil ? detail : "最终结果为空或超过 48 KB"
        }
        return phase
    }
}

struct ExecutionEvents {
    let executor: Executor
    private(set) var sessionID: String?
    private(set) var output: String?
    private(set) var completed = false
    private var lastActivity: String?

    init(executor: Executor) { self.executor = executor }

    mutating func consume(_ line: Data) -> String? {
        guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
        let activity = executor == .codex ? codex(event) : antigravity(event)
        guard let activity, activity != lastActivity else { return nil }
        lastActivity = activity
        return activity
    }

    private mutating func codex(_ event: [String: Any]) -> String? {
        switch event["type"] as? String {
        case "thread.started":
            sessionID = event["thread_id"] as? String
            return "已建立执行会话"
        case "turn.started": return "轮次已启动"
        case "turn.completed":
            completed = true
            return nil
        case "turn.failed":
            completed = false
            return nil
        case "item.started", "item.completed":
            guard let item = event["item"] as? [String: Any] else { return nil }
            switch item["type"] as? String {
            case "agent_message":
                if event["type"] as? String == "item.completed" {
                    output = item["text"] as? String
                }
                return "正在生成回复"
            case "reasoning": return "正在分析"
            case "command_execution", "mcp_tool_call": return "正在处理工具步骤"
            default: return nil
            }
        default: return nil
        }
    }

    private mutating func antigravity(_ event: [String: Any]) -> String? {
        switch event["event"] as? String {
        case "init":
            sessionID = event["conversation_id"] as? String
            return "已建立执行会话"
        case "step_update": return "收到执行步骤更新"
        case "result":
            guard let result = event["result"] as? [String: Any] else { return nil }
            completed = result["status"] as? String == "SUCCESS"
            output = result["response"] as? String
            return nil
        default: return nil
        }
    }
}
