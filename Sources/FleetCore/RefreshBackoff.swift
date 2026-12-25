import Foundation

/// 自动刷新额外等待时间。只对网络错误和无新数据的限流逐步退避。
public enum RefreshBackoff {
    public static func next(current: TimeInterval, snapshot: ProviderQuotaSnapshot) -> TimeInterval {
        switch snapshot.status {
        case .error:
            return min(max(current * 2, 60), 15 * 60)
        case .stale where snapshot.windows.isEmpty:
            return min(max(current * 2, 60), 15 * 60)
        default:
            return 0
        }
    }
}
