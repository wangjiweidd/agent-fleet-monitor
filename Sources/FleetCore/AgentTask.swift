import Foundation

public enum AgentTaskState: String, Codable, Sendable {
    case running, waitingApproval, waitingInput, completed, interrupted, failed, idle, unknown
    public var label: String {
        switch self {
        case .running: return "进行中"
        case .waitingApproval: return "等待确认"
        case .waitingInput: return "等待输入"
        case .completed: return "已完成"
        case .interrupted: return "已中断"
        case .failed: return "执行失败"
        case .idle: return "会话空闲"
        case .unknown: return "状态待核实"
        }
    }
    public var needsAttention: Bool { self == .waitingApproval || self == .waitingInput || self == .failed }
    public var isActive: Bool { self == .running || self == .waitingApproval || self == .waitingInput }
}

public struct AgentTaskRecord: Codable, Identifiable, Sendable {
    public var id: String
    public var provider: Provider
    public var title: String
    public var projectPath: String
    public var state: AgentTaskState
    public var updatedAt: Date
    public var source: String
    public var desktopSessionID: String?
    public var activity: String?
    public var terminalTTY: String?
    public var runnerPID: Int32?
    public var sourceDisplayName: String {
        if source == "codex-cay-local-turns" { return "cay" }
        if source == "claude-cli-sessions" { return "cld" }
        return provider == .claude ? "Claude Code" : provider.displayName
    }
    public var isTerminalTask: Bool { source == "claude-cli-sessions" || source == "codex-cay-local-turns" }
    public var terminalDisplayName: String? {
        guard let tty = terminalTTY else { return nil }
        if tty.hasPrefix("ttys"), let index = Int(tty.dropFirst(4)), index >= 0, index < 100_000 {
            return "终端 \(index + 1)"
        }
        return "终端"
    }
    public init(id: String, provider: Provider, title: String, projectPath: String,
                state: AgentTaskState, updatedAt: Date, source: String, desktopSessionID: String? = nil,
                activity: String? = nil, terminalTTY: String? = nil, runnerPID: Int32? = nil) {
        self.id = id; self.provider = provider; self.title = title; self.projectPath = projectPath
        self.state = state; self.updatedAt = updatedAt; self.source = source; self.desktopSessionID = desktopSessionID
        self.activity = activity; self.terminalTTY = terminalTTY; self.runnerPID = runnerPID
    }
    /// Unknown metadata is history, not evidence of a currently executing task.
    public func isCurrent(at now: Date = Date()) -> Bool {
        if state.isActive { return true }
        if provider == .antigravity && source == "antigravity-desktop-tasks" && state == .idle { return true }
        guard state == .completed || state == .failed || state == .interrupted else { return false }
        return true
    }
    public var projectName: String { projectPath.isEmpty ? "未关联项目" : URL(fileURLWithPath: projectPath).lastPathComponent }
    public func unconfirmed() -> Self {
        var copy = self; if state.isActive { copy.state = .unknown }; return copy
    }
}
