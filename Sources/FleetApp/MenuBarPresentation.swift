import FleetCore
import Foundation

/// Menu-bar information is current data or an explicit status, never an unmarked cached amount.
struct MenuBarPresentation {
    enum State { case normal, low, exhausted, pending, issue }
    struct Item {
        let provider: Provider
        let text: String
        let detail: String
        let state: State
    }
    let items: [Item]

    init(snapshots: [Provider: ProviderQuotaSnapshot], warnBelow: Double) {
        items = Provider.monitored.compactMap { provider in
            guard let snapshot = snapshots[provider] else { return nil }
            let note = snapshot.note ?? ""
            guard snapshot.status == .ok else {
                let text: String
                switch snapshot.status {
                case .authRequired:
                    if note.contains("钥匙串") || note.contains("授权") { text = "需授权" }
                    else if note.contains("未通过验证") { text = "需验证" }
                    else if note.contains("登录") || note.contains("会话已失效") { text = "需登录" }
                    else { text = "需连接" }
                case .stale: text = "待刷新"
                case .unavailable: text = note.contains("尚未接入") ? "未接入" : "暂不可读"
                case .error: text = note.contains("429") || note.contains("频率") || note.contains("限流") ? "查询受限" : "读取失败"
                case .ok: text = "暂不可读"
                }
                let reason = note.replacingOccurrences(of: "显示上次获取的数据；", with: "")
                return Item(provider: provider, text: text, detail: reason.isEmpty ? text : reason,
                            state: snapshot.status == .stale ? .pending : .issue)
            }
            if provider == .workBuddy || provider == .qwenWork {
                if let amount = snapshot.windows.first(where: { $0.name == "积分" })?.remainingAmountText,
                   !amount.isEmpty {
                    let numeric = Double(amount.replacingOccurrences(of: ",", with: ""))
                    return Item(provider: provider, text: amount, detail: "剩余 \(amount) 积分",
                                state: numeric == 0 ? .exhausted : .normal)
                }
            } else {
                let windows = snapshot.windows.filter { $0.name != "额外额度" }
                let values = windows.compactMap { window -> (QuotaWindow, Double)? in
                    guard let used = window.usedPercent, used.isFinite, (0...100).contains(used) else { return nil }
                    return (window, 100 - used)
                }
                if provider == .antigravity, let groups = snapshot.quotaGroups, !groups.isEmpty {
                    let pools = groups.flatMap { group in
                        group.windows.compactMap { window -> (name: String, period: String, remaining: Double)? in
                            guard let used = window.usedPercent, used.isFinite, (0...100).contains(used) else { return nil }
                            return (group.name, window.name, 100 - used)
                        }
                    }
                    if let lowest = pools.min(by: { $0.remaining < $1.remaining }) {
                        let modelMinimum = values.map(\.1).min() ?? 100
                        if lowest.remaining <= modelMinimum {
                            return Item(provider: provider, text: "\(Self.windowLabel(lowest.period)) \(Self.percent(lowest.remaining))%",
                                        detail: pools.map { "\($0.name) \(Self.windowLabel($0.period))剩余 \(Self.percent($0.remaining))%" }.joined(separator: "；"),
                                        state: lowest.remaining == 0 ? .exhausted : lowest.remaining <= max(0, warnBelow) ? .low : .normal)
                        }
                    }
                }
                if provider == .antigravity, let lowest = values.min(by: { $0.1 < $1.1 }) {
                    let poolDetails = (snapshot.quotaGroups ?? []).flatMap { group in
                        group.windows.compactMap { window -> String? in
                            guard let used = window.usedPercent, used.isFinite, (0...100).contains(used) else { return nil }
                            return "\(group.name) \(Self.windowLabel(window.name))剩余 \(Self.percent(100 - used))%"
                        }
                    }
                    return Item(provider: provider, text: "模型 \(Self.percent(lowest.1))%",
                                detail: "最低模型：\(lowest.0.name)；" + (values.map { "\($0.0.name)剩余 \(Self.percent($0.1))%" } + poolDetails).joined(separator: "；"),
                                state: lowest.1 == 0 ? .exhausted : lowest.1 <= max(0, warnBelow) ? .low : .normal)
                }
                if let lowest = values.min(by: { $0.1 < $1.1 }),
                   let primary = values.first(where: { $0.0.name == provider.primaryWindowName }) {
                    let selected = lowest.1 <= max(0, warnBelow) ? lowest : primary
                    let prefix = selected.0.name == provider.primaryWindowName ? "" : "\(Self.windowLabel(selected.0.name)) "
                    let percent = Self.percent(selected.1)
                    return Item(provider: provider, text: "\(prefix)\(percent)%",
                                detail: values.map { "\(Self.windowLabel($0.0.name))剩余 \(Self.percent($0.1))%" }.joined(separator: "；"),
                                state: selected.1 == 0 ? .exhausted : selected.1 <= max(0, warnBelow) ? .low : .normal)
                }
            }
            return Item(provider: provider, text: "暂不可读", detail: "未取得可用的当前额度", state: .issue)
        }
    }

    /// Failures take precedence, then exhausted/low quotas; rotate peers rather than hiding an issue.
    var rotationItems: [Item] {
        let issues = items.filter { $0.state == .issue }
        if !issues.isEmpty { return issues }
        let quotas = items.filter { $0.state == .exhausted || $0.state == .low }
        if !quotas.isEmpty { return quotas }
        let live = items.filter { $0.state == .normal }
        return live.isEmpty ? items : live
    }

    var hasIssue: Bool { items.contains { $0.state == .issue } }
    var tooltip: String {
        (["Agent Fleet · 点击查看额度与当前任务"] + items.map { "\($0.provider.displayName)：\($0.detail)" }).joined(separator: "\n")
    }

    private static func percent(_ remaining: Double) -> String {
        remaining > 0 && remaining < 1 ? "<1" : String(Int(remaining))
    }
    private static func windowLabel(_ name: String) -> String {
        ["7天", "周", "周额度"].contains(name) ? "周" : name == "5小时" ? "5 小时" : name
    }
}
