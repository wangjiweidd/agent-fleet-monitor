import Foundation
import FleetCore

@main struct Check {
    static func snapshot(_ provider: Provider, status: SnapshotStatus = .ok,
                         windows: [QuotaWindow], note: String? = nil) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(provider: provider, windows: windows, fetchedAt: Date(),
                              status: status, source: "fixture", note: note)
    }
    static func main() {
        let healthy = snapshot(.muse, windows: [QuotaWindow(name: "周额度", usedPercent: 16, resetsAt: nil)])
        let credit = snapshot(.workBuddy, windows: [QuotaWindow(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "5,000.06")])
        let normal = MenuBarPresentation(snapshots: [.muse: healthy, .workBuddy: credit], warnBelow: 15)
        precondition(normal.rotationItems.map(\.text) == ["84%", "5,000.06"])
        precondition(normal.tooltip.contains("剩余 5,000.06 积分"))
        precondition(!normal.hasIssue)

        let failed = snapshot(.muse, status: .authRequired, windows: [], note: "Muse 网页会话已失效，请在 Chrome 中重新登录 muse.ai")
            .preservingAvailableData(from: healthy)
        let error = MenuBarPresentation(snapshots: [.muse: failed, .workBuddy: credit], warnBelow: 15)
        precondition(error.rotationItems.count == 1 && error.rotationItems[0].text == "需登录")
        precondition(error.hasIssue && !error.rotationItems[0].text.contains("84"))
        precondition(error.tooltip.contains("Muse：Muse 网页会话已失效"))

        let keychain = snapshot(.muse, status: .authRequired, windows: healthy.windows,
                                note: "请在监控设置中点击「连接 Muse」，允许系统钥匙串访问")
        precondition(MenuBarPresentation(snapshots: [.muse: keychain], warnBelow: 15).items[0].text == "需授权")
        let unverified = snapshot(.workBuddy, status: .authRequired, windows: credit.windows,
                                  note: "WorkBuddy 网页请求未通过验证，请在 Chrome 打开用量页确认登录")
        precondition(MenuBarPresentation(snapshots: [.workBuddy: unverified], warnBelow: 15).items[0].text == "需验证")

        let exhausted = snapshot(.codex, windows: [QuotaWindow(name: "5小时", usedPercent: 20, resetsAt: nil),
                                                    QuotaWindow(name: "7天", usedPercent: 100, resetsAt: nil)])
        let blocked = MenuBarPresentation(snapshots: [.codex: exhausted, .muse: healthy], warnBelow: 15)
        precondition(blocked.rotationItems.count == 1 && blocked.rotationItems[0].text == "周 0%")
        precondition(blocked.rotationItems[0].state == .exhausted)
        let removed = snapshot(.claude, status: .authRequired, windows: [], note: "Claude 登录失效")
        let remaining = MenuBarPresentation(snapshots: [.claude: removed, .muse: healthy], warnBelow: 15)
        precondition(remaining.items.count == 1 && remaining.items[0].provider == .muse)
        precondition(!remaining.hasIssue && !remaining.tooltip.contains("Claude"))
        let low = snapshot(.codex, windows: [QuotaWindow(name: "5小时", usedPercent: 89, resetsAt: nil)])
        precondition(MenuBarPresentation(snapshots: [.codex: low], warnBelow: 15).items[0].state == .low)
        let fractional = snapshot(.codex, windows: [QuotaWindow(name: "5小时", usedPercent: 99.5, resetsAt: nil)])
        precondition(MenuBarPresentation(snapshots: [.codex: fractional], warnBelow: 15).items[0].text == "<1%")

        let stale = snapshot(.muse, status: .stale, windows: healthy.windows)
        precondition(MenuBarPresentation(snapshots: [.muse: stale], warnBelow: 15).items[0].text == "待刷新")
        let gemini = snapshot(.gemini, windows: [QuotaWindow(name: "5小时", usedPercent: 24, resetsAt: nil),
                                                QuotaWindow(name: "周", usedPercent: 100, resetsAt: nil)])
        let geminiMenu = MenuBarPresentation(snapshots: [.gemini: gemini], warnBelow: 15)
        precondition(geminiMenu.items[0].text == "周 0%" && geminiMenu.items[0].state == .exhausted)
        precondition(geminiMenu.tooltip.contains("Gemini") && geminiMenu.tooltip.contains("5 小时剩余 76%"))
        let antigravity = snapshot(.antigravity, windows: [QuotaWindow(name: "示例模型 A", usedPercent: 20, resetsAt: nil),
                                                          QuotaWindow(name: "示例模型 B", usedPercent: 99.5, resetsAt: nil)])
        let antigravityMenu = MenuBarPresentation(snapshots: [.antigravity: antigravity], warnBelow: 15)
        precondition(antigravityMenu.items[0].text == "模型 <1%" && antigravityMenu.items[0].state == .low)
        precondition(antigravityMenu.tooltip.contains("最低模型：示例模型 B") && antigravityMenu.tooltip.contains("示例模型 A剩余 80%"))
        let oldAntigravity = snapshot(.antigravity, status: .unavailable, windows: antigravity.windows, note: "请保持 App 运行")
        precondition(MenuBarPresentation(snapshots: [.antigravity: oldAntigravity], warnBelow: 15).items[0].text == "暂不可读")
        let weeklyPool = QuotaGroup(name: "示例模型组", windows: [.init(name: "周", usedPercent: 100, resetsAt: nil), .init(name: "5小时", usedPercent: 0, resetsAt: nil)])
        let fullModels = [QuotaWindow(name: "示例模型 A", usedPercent: 0, resetsAt: nil)]
        let weeklySnapshot = ProviderQuotaSnapshot(provider: .antigravity, windows: fullModels, fetchedAt: Date(), status: .ok, source: "fixture", quotaGroups: [weeklyPool])
        let weeklyMenu = MenuBarPresentation(snapshots: [.antigravity: weeklySnapshot], warnBelow: 15)
        precondition(weeklyMenu.items[0].text == "周 0%" && weeklyMenu.items[0].state == .exhausted)
        precondition(weeklyMenu.tooltip.contains("示例模型组 周剩余 0%") && weeklyMenu.tooltip.contains("5 小时剩余 100%"))
        let scarceModel = ProviderQuotaSnapshot(provider: .antigravity, windows: antigravity.windows, fetchedAt: Date(), status: .ok, source: "fixture",
                                              quotaGroups: [.init(name: "示例组", windows: [.init(name: "周", usedPercent: 5, resetsAt: nil)])])
        let scarceMenu = MenuBarPresentation(snapshots: [.antigravity: scarceModel], warnBelow: 15)
        precondition(scarceMenu.items[0].text == "模型 <1%" && scarceMenu.tooltip.contains("示例组 周剩余 95%"))
        let zeroCredit = snapshot(.qwenWork, windows: [QuotaWindow(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "0.00")])
        precondition(MenuBarPresentation(snapshots: [.qwenWork: zeroCredit], warnBelow: 15).items[0].state == .exhausted)
        let malformed = snapshot(.codex, windows: [QuotaWindow(name: "5小时", usedPercent: .nan, resetsAt: nil)])
        precondition(MenuBarPresentation(snapshots: [.codex: malformed], warnBelow: 15).items[0].text == "暂不可读")
        print("PASS units, stale-data exclusion, login vs authorization, issue priority, secondary quota exhaustion and sub-1% precision")
    }
}
