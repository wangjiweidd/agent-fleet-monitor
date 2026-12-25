import Foundation

/// Keeps selected sessions until dismissed, including temporarily unconfirmed sessions.
public struct TaskListSelection: Codable, Sendable {
    public private(set) var records: [String: AgentTaskRecord] = [:]
    public private(set) var dismissedAt: [String: Date] = [:]
    public init() {}

    /// Account-bound sources must not retain another account's task titles across a switch/restart.
    public mutating func restrict(source: String, idPrefix: String?) {
        records = records.filter { entry in
            entry.value.source != source || idPrefix.map { !($0.isEmpty) && entry.key.hasPrefix($0) } == true
        }
    }

    public mutating func update(_ tasks: [AgentTaskRecord], now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-14 * 24 * 60 * 60)
        records = records.filter { $0.value.updatedAt >= cutoff }
        // A dismissal older than the window can no longer match any listed task; drop it so the file stops growing.
        dismissedAt = dismissedAt.filter { $0.value >= cutoff }
        let observedIDs = Set(tasks.map(\.id))
        for id in Array(records.keys) where !observedIDs.contains(id) {
            records[id] = records[id]?.unconfirmed()
        }
        for task in tasks where task.updatedAt >= cutoff {
            if let dismissed = dismissedAt[task.id] {
                guard task.isCurrent(), task.updatedAt > dismissed else { continue }
                dismissedAt.removeValue(forKey: task.id)
            }
            if records[task.id] != nil || task.isCurrent() {
                records[task.id] = task
            }
        }
    }

    public mutating func dismiss(_ task: AgentTaskRecord) {
        dismissedAt[task.id] = task.updatedAt
        records.removeValue(forKey: task.id)
    }

    /// Reverses a just-dismissed task without touching the original source record.
    public mutating func restore(_ task: AgentTaskRecord) {
        dismissedAt.removeValue(forKey: task.id)
        records[task.id] = task
    }
}
