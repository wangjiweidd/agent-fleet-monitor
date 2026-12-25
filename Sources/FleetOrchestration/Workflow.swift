import Foundation

public enum Executor: String, Codable, Sendable {
    case codex, antigravity
}

public struct WorkItem: Codable, Sendable {
    public let id: String
    public let executor: Executor
    public let prompt: String
    public let dependencies: [String]?

    public init(id: String, executor: Executor, prompt: String, dependencies: [String]? = nil) {
        self.id = id
        self.executor = executor
        self.prompt = prompt
        self.dependencies = dependencies
    }
}

public struct Workflow: Codable, Sendable {
    public let workspace: String
    public let tasks: [WorkItem]
    public let timeoutSeconds: Int?

    public init(workspace: String, tasks: [WorkItem], timeoutSeconds: Int? = nil) {
        self.workspace = workspace
        self.tasks = tasks
        self.timeoutSeconds = timeoutSeconds
    }

    var executionTimeout: Int { timeoutSeconds ?? 300 }

    public func validate() throws {
        guard (1...3_600).contains(executionTimeout) else {
            throw WorkflowError.invalid("timeoutSeconds 必须在 1 到 3600 之间")
        }
        guard workspace.hasPrefix("/"),
              (try? URL(fileURLWithPath: workspace).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw WorkflowError.invalid("workspace 必须是可访问的绝对目录")
        }
        let ids = Set(tasks.map(\.id))
        guard !tasks.isEmpty, ids.count == tasks.count,
              tasks.allSatisfy({ !$0.id.isEmpty && !$0.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkflowError.invalid("任务须有唯一 ID 和非空 prompt")
        }
        var resolved = Set<String>()
        var remaining = tasks
        while !remaining.isEmpty {
            let ready = remaining.filter { Set($0.dependencies ?? []).isSubset(of: resolved) }
            guard !ready.isEmpty else { throw WorkflowError.invalid("任务依赖缺失或存在循环") }
            resolved.formUnion(ready.map(\.id))
            remaining.removeAll { resolved.contains($0.id) }
        }
    }
}

public enum WorkflowError: LocalizedError {
    case invalid(String)
    case incomplete

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .incomplete: return "有任务失败或未满足依赖，请查看状态文件"
        }
    }
}

public enum WorkPhase: String, Codable, Sendable {
    case queued, running, succeeded, failed, blocked, cancelled, timedOut, unknown
}

public struct WorkProgress: Codable, Sendable {
    public let id: String
    public let executor: Executor
    public var attemptID: UUID?
    public var nativeSessionID: String?
    public var phase: WorkPhase = .queued
    public var activity: String?
    public var output: String?
    public var updatedAt: Date = Date()
}

public struct WorkflowProgress: Codable, Sendable {
    public let id: UUID
    public let tasks: [WorkProgress]

    public static func read(from file: URL) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self, from: Data(contentsOf: file))
    }
}
