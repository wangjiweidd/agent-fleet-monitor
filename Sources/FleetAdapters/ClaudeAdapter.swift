import Foundation
import FleetCore

/// Claude 桌面 App：用已有 App 会话后台查询；本地历史文件用于离线采样。
/// 文件：~/Library/Application Support/Claude/plan-usage-history.json
/// 结构（version 2）：{"samples": [{"t": unix毫秒, "u": {"fh": 5小时%, "sd": 7天%}}, …]}
public struct ClaudeAdapter: QuotaAdapter {
    public let provider: Provider = .claude
    public let sourceDescription = "local-file"

    /// 采样超过此时长没更新 → 标记 stale；Claude 运行中也可能暂停后台采样。
    private let staleAfter: TimeInterval = 30 * 60

    private let historyURL: URL
    private let preferDesktopUI: Bool

    public init(historyURL: URL? = nil, preferDesktopUI: Bool? = nil) {
        self.preferDesktopUI = preferDesktopUI ?? (historyURL == nil)
        if let historyURL {
            self.historyURL = historyURL
        } else {
            self.historyURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
        }
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        let now = Date()
        let subscription = preferDesktopUI ? await ClaudeDesktopUsage.read() : nil
        if let live = subscription?.values {
            return ProviderQuotaSnapshot(
                provider: .claude,
                windows: [
                    QuotaWindow(name: "5小时", usedPercent: live.fiveHour, resetsAt: live.fiveHourReset),
                    QuotaWindow(name: "7天", usedPercent: live.sevenDay, resetsAt: live.sevenDayReset),
                ],
                fetchedAt: Date(), status: .ok, source: "claude-desktop-session",
                note: "来自 Claude 订阅用量；不切换窗口"
            )
        }
        // API failures must preserve the last live snapshot, not overwrite it with old history.
        if let subscription, subscription.status != .unavailable {
            return ProviderQuotaSnapshot(provider: .claude, windows: [], fetchedAt: now,
                status: subscription.status, source: "claude-desktop-session", note: subscription.reason)
        }
        func unavailable(_ note: String) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(
                provider: .claude, windows: [], fetchedAt: now,
                status: .unavailable, source: sourceDescription, note: note
            )
        }
        guard let data = try? Data(contentsOf: historyURL) else {
            return unavailable("找不到用量文件，打开一次 Claude App")
        }
        guard let parsed = Self.parse(data: data) else {
            return unavailable("用量文件格式变化，等待适配")
        }
        let windows = [
            QuotaWindow(name: "5小时", usedPercent: parsed.fiveHourPercent, resetsAt: parsed.fiveHourReset, resetsAtIsEstimate: true),
            QuotaWindow(name: "7天", usedPercent: parsed.sevenDayPercent, resetsAt: parsed.sevenDayReset, resetsAtIsEstimate: true),
        ]
        if now.timeIntervalSince(parsed.sampledAt) > staleAfter {
            let reason = subscription?.reason
            let note = reason.map { "Claude 用量不可读：\($0)；本地用量未更新" }
                ?? "本地用量未更新"
            return ProviderQuotaSnapshot(
                provider: .claude, windows: windows, fetchedAt: parsed.sampledAt,
                status: .stale, source: sourceDescription,
                note: note
            )
        }
        return ProviderQuotaSnapshot(
            provider: .claude, windows: windows, fetchedAt: parsed.sampledAt,
            status: .ok, source: sourceDescription
        )
    }

    struct ParsedUsage {
        let fiveHourPercent: Double?
        let sevenDayPercent: Double?
        let sampledAt: Date
        let fiveHourReset: Date?
        let sevenDayReset: Date?
    }

    /// 纯函数：只做解析，方便单测。version 字段漂移也不怕，只认 samples 结构。
    static func parse(data: Data) -> ParsedUsage? {
        guard let json = JSONHelpers.dictionary(from: data),
              let samples = json["samples"] as? [[String: Any]],
              let last = samples.last,
              let t = JSONHelpers.number(last["t"]),
              let u = last["u"] as? [String: Any]
        else { return nil }
        let now = Date()
        return ParsedUsage(
            fiveHourPercent: JSONHelpers.number(u["fh"]),
            sevenDayPercent: JSONHelpers.number(u["sd"]),
            sampledAt: Date(timeIntervalSince1970: t / 1000.0),
            fiveHourReset: Self.estimateReset(samples: samples, key: "fh", window: 5 * 3600, now: now),
            sevenDayReset: Self.estimateReset(samples: samples, key: "sd", window: 7 * 86400, now: now)
        )
    }

    /// 估算滚动窗口的清空时刻：真实窗口起点落在“最后一个 0 采样”和
    /// “本轮第一个非零采样”之间，取中点 + 窗口时长。
    /// 官方文件不给重置时间戳，这是能从本地数据做出的最好估计；
    /// 算出来已是过去时间 → 返回 nil，UI 不显示倒计时。
    static func estimateReset(samples: [[String: Any]], key: String, window: TimeInterval, now: Date) -> Date? {
        var runStartMs: Double?
        var zeroBeforeMs: Double?
        for sample in samples.reversed() {
            let t = JSONHelpers.number(sample["t"])
            let v = (sample["u"] as? [String: Any]).flatMap { JSONHelpers.number($0[key]) }
            if let t, let v, v > 0 {
                runStartMs = t
                continue
            }
            if runStartMs != nil, zeroBeforeMs == nil, let t {
                zeroBeforeMs = t
            }
            break
        }
        guard let startMs = runStartMs else { return nil }
        let windowStartMs = zeroBeforeMs.map { ($0 + startMs) / 2 } ?? startMs
        let reset = Date(timeIntervalSince1970: windowStartMs / 1000).addingTimeInterval(window)
        return reset > now ? reset : nil
    }
}
