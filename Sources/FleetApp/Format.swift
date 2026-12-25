import Foundation

enum Format {
    /// "3小时12分后" / "45分后" / "即将重置"
    static func countdown(to date: Date, relativeTo now: Date = Date()) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        guard seconds > 0 else { return "即将重置" }
        if seconds >= 86400 { return "\(seconds / 86400)天\((seconds % 86400) / 3600)小时后" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0 { return "\(h)小时\(m)分后" }
        return "\(m)分后"
    }

    /// A complete, short reset line for narrow cards; detailed timing remains in the tooltip.
    static func resetSummary(to date: Date, relativeTo now: Date = Date(), estimated: Bool = false, compact: Bool = false) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        guard seconds >= 60 else { return "即将重置" }
        let prefix = estimated ? "约" : ""
        if compact {
            if seconds >= 86400 {
                let hours = (seconds % 86400) / 3600
                return "\(prefix)\(seconds / 86400)d" + (hours > 0 ? " \(hours)h" : "")
            }
            if seconds >= 3600 {
                let minutes = (seconds % 3600) / 60
                return "\(prefix)\(seconds / 3600)h" + (minutes > 0 ? " \(minutes)m" : "")
            }
            return "\(prefix)\(seconds / 60)m"
        }
        if seconds >= 86400 { return "\(prefix)\(seconds / 86400)天\((seconds % 86400) / 3600)小时后重置" }
        if seconds >= 3600 { return "\(prefix)\(seconds / 3600)小时\((seconds % 3600) / 60)分后重置" }
        return "\(prefix)\(seconds / 60)分后重置"
    }

    /// "刚刚更新" / "3分钟前更新" / "2小时前更新"
    static func ago(from date: Date, relativeTo now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "刚刚更新" }
        if seconds < 3600 { return "\(seconds / 60)分钟前更新" }
        return "\(seconds / 3600)小时前更新"
    }
}
