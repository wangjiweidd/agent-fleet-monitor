import FleetCore
import SwiftUI

/// 状态颜色：按“剩余额度”判定。
enum FleetStatus {
    /// 菜单栏不能用过期数字亮绿灯；若已有可靠的低额度警告则优先显示红色。
    static func summaryColor(in snapshots: [Provider: ProviderQuotaSnapshot], warnBelow: Double) -> Color {
        let liveValues = snapshots.values.flatMap { snapshot -> [Double] in
            guard snapshot.status == .ok else { return [] }
            return snapshot.windows.filter { $0.name != "额外额度" }
                .compactMap { FleetTheme.remaining($0) }
        }
        if let lowest = liveValues.min(), lowest <= warnBelow { return FleetTheme.critical }
        guard Provider.monitored.allSatisfy({ provider in
            snapshots[provider]?.status == .ok && snapshots[provider]?.windows.contains(where: { $0.name != "额外额度" && ($0.remainingAmountText != nil || FleetTheme.remaining($0) != nil) }) == true
        }) else { return .gray }
        return color(remaining: liveValues.min(), warnBelow: warnBelow)
    }

    /// warnBelow: 剩余低于此值标红；低于 warnBelow+15 标黄；否则绿
    static func color(remaining: Double?, warnBelow: Double) -> Color {
        FleetTheme.quotaColor(remaining: remaining, warnAt: warnBelow)
    }
}
