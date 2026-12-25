import Darwin
import Foundation

public struct WorkflowRunner: Sendable {
    public init() {}

    public static var defaultStateDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentFleetMonitor/workflows", isDirectory: true)
    }

    public func run(
        _ workflow: Workflow,
        stateDirectory: URL,
        cancellation: WorkflowCancellation = WorkflowCancellation(),
        onStart: @Sendable (URL) async -> Void = { _ in }
    ) async throws -> URL {
        try workflow.validate()
        let progress = try ProgressStore(tasks: workflow.tasks, base: stateDirectory)
        await onStart(progress.file)

        var waiting = workflow.tasks
        var running = Set<String>()
        var phases: [String: WorkPhase] = [:]
        try await withThrowingTaskGroup(of: (String, WorkPhase).self) { group in
            while !waiting.isEmpty || !running.isEmpty {
                for task in waiting {
                    let dependencies = task.dependencies ?? []
                    if cancellation.isRequested {
                        try progress.update(task.id) {
                            $0.phase = .cancelled
                            $0.activity = "派发前已取消"
                        }
                        phases[task.id] = .cancelled
                    } else if dependencies.contains(where: {
                        switch phases[$0] {
                        case .failed, .blocked, .cancelled, .timedOut, .unknown: return true
                        default: return false
                        }
                    }) {
                        try progress.update(task.id) {
                            $0.phase = .blocked
                            $0.activity = "前置任务未成功"
                        }
                        phases[task.id] = .blocked
                    } else if running.count < 2 && dependencies.allSatisfy({ phases[$0] == .succeeded }) {
                        try progress.update(task.id) {
                            $0.phase = .running
                            $0.attemptID = UUID()
                            $0.activity = "正在启动执行器"
                        }
                        phases[task.id] = .running
                        running.insert(task.id)
                        group.addTask {
                            let phase = try await Task.detached(priority: .utility) {
                                do {
                                    return try CLIExecution.run(task, workspace: workflow.workspace, progress: progress,
                                                                timeout: workflow.executionTimeout, cancellation: cancellation)
                                } catch {
                                    try progress.update(task.id) {
                                        $0.phase = .unknown
                                        $0.activity = "执行事件读取中断，结果待核实"
                                    }
                                    return .unknown
                                }
                            }.value
                            return (task.id, phase)
                        }
                    }
                }
                waiting.removeAll { phases[$0.id] != nil }
                if let (id, phase) = try await group.next() {
                    phases[id] = phase
                    running.remove(id)
                }
            }
        }
        guard phases.values.allSatisfy({ $0 == .succeeded }) else { throw WorkflowError.incomplete }
        return progress.file
    }
}

final class ProgressStore: @unchecked Sendable {
    let file: URL
    private let lock = NSLock()
    private let runLease: RunLease
    private let runID = UUID()
    private var records: [WorkProgress]

    init(tasks: [WorkItem], base: URL) throws {
        records = tasks.map { WorkProgress(id: $0.id, executor: $0.executor) }
        let directory = base.appendingPathComponent(runID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        runLease = try RunLease(directory: directory)
        file = directory.appendingPathComponent("progress.json")
        try save(records)
    }

    func update(_ id: String, change: (inout WorkProgress) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw WorkflowError.invalid("未知的任务 ID")
        }
        var next = records
        change(&next[index])
        next[index].updatedAt = Date()
        try save(next)
        records = next
    }

    func dependencyResults(for ids: [String]) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var results: [String: String] = [:]
        for record in records where ids.contains(record.id) {
            results[record.id] = record.output
        }
        return results
    }

    private func save(_ records: [WorkProgress]) throws {
        try Self.save(WorkflowProgress(id: runID, tasks: records), to: file)
    }

    static func save(_ progress: WorkflowProgress, to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(progress)
        try data.write(to: file, options: .atomic)
    }
}

public final class WorkflowCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false

    public init() {}

    public func request() {
        lock.lock()
        requested = true
        lock.unlock()
    }

    var isRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }
}

private final class RunLease {
    private let fd: Int32

    init(directory: URL) throws {
        let path = directory.appendingPathComponent("runner.lock").path
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw WorkflowError.invalid("无法打开运行锁") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw WorkflowError.invalid("无法取得运行锁，任务可能仍在执行")
        }
        fd = descriptor
    }

    deinit { close(fd) }
}

public extension WorkflowRunner {
    /// Reconcile an abandoned snapshot without starting any agents.
    @discardableResult
    func reconcile(_ file: URL) throws -> Int {
        let directory = file.deletingLastPathComponent()
        guard file.lastPathComponent == "progress.json",
              let expectedID = UUID(uuidString: directory.lastPathComponent) else {
            throw WorkflowError.invalid("请选择 Fleet 生成的 progress.json")
        }
        let lease = try RunLease(directory: directory)
        return try withExtendedLifetime(lease) {
            let saved = try WorkflowProgress.read(from: file)
            guard saved.id == expectedID else { throw WorkflowError.invalid("运行 ID 与目录不匹配") }
            var changed = 0
            let tasks = saved.tasks.map { task -> WorkProgress in
                var task = task
                switch task.phase {
                case .running:
                    task.phase = .unknown
                    task.activity = "上次调度异常退出，原生运行结果待核实"
                case .queued:
                    task.phase = .blocked
                    task.activity = "上次调度结束前未派发"
                default:
                    return task
                }
                changed += 1
                task.updatedAt = Date()
                return task
            }
            if changed > 0 { try ProgressStore.save(WorkflowProgress(id: saved.id, tasks: tasks), to: file) }
            return changed
        }
    }
}
