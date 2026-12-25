import Foundation
import FleetCore

/// Shared parsing and retry policy for Claude usage responses. No credential access.
public enum ClaudeSubscriptionUsage {
    public struct Values {
        public let fiveHour: Double
        public let sevenDay: Double
        public let fiveHourReset: Date?
        public let sevenDayReset: Date?
    }

    struct ReadResult {
        let values: Values?
        let reason: String?
        var status: SnapshotStatus = .unavailable
    }

    public static func parse(_ data: Data) -> Values? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fiveHour = root["five_hour"] as? [String: Any],
              let sevenDay = root["seven_day"] as? [String: Any],
              let five = (fiveHour["utilization"] as? NSNumber)?.doubleValue,
              let seven = (sevenDay["utilization"] as? NSNumber)?.doubleValue,
              (0...100).contains(five), (0...100).contains(seven) else { return nil }
        return Values(
            fiveHour: five, sevenDay: seven,
            fiveHourReset: date(fiveHour["resets_at"]),
            sevenDayReset: date(sevenDay["resets_at"])
        )
    }

    private static func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    public static func retryDelay(retryAfter: String?, now: Date = Date()) -> TimeInterval {
        let seconds = retryAfter.flatMap(Double.init)
        let date = retryAfter.flatMap { value -> Date? in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            return formatter.date(from: value)
        }
        let delay = seconds ?? date?.timeIntervalSince(now) ?? 0
        return delay.isFinite ? max(900, delay) : 900
    }

}
