import Foundation

/// 单个额度窗口（5 小时 / 周）。字段缺失时为 nil，UI 不伪造数字。
public struct QuotaWindow: Codable, Equatable {
    public let name: String
    public let usedPercent: Double?
    public let resetsAt: Date?
    /// 原始来源显示的剩余绝对数量，例如 100 亿 token。
    public let remainingAmountText: String?
    /// resetsAt 为估算值（非官方给出）时为 true，UI 显示“约”
    public let resetsAtIsEstimate: Bool

    public init(name: String, usedPercent: Double?, resetsAt: Date?, resetsAtIsEstimate: Bool = false, remainingAmountText: String? = nil) {
        self.name = name
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.remainingAmountText = remainingAmountText
        self.resetsAtIsEstimate = resetsAtIsEstimate
    }

    private enum CodingKeys: String, CodingKey {
        case name, usedPercent, resetsAt, resetsAtIsEstimate, remainingAmountText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        usedPercent = try c.decodeIfPresent(Double.self, forKey: .usedPercent)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        remainingAmountText = try c.decodeIfPresent(String.self, forKey: .remainingAmountText)
        // 旧缓存没有这个键，缺省按 false 处理
        resetsAtIsEstimate = try c.decodeIfPresent(Bool.self, forKey: .resetsAtIsEstimate) ?? false
    }
}

/// A quota pool explicitly described by the source, with independent period windows.
public struct QuotaGroup: Codable, Equatable {
    public let name: String
    public let windows: [QuotaWindow]
    /// Source-declared members; nil when an older cache or source omits the list.
    public let modelNames: [String]?

    public init(name: String, windows: [QuotaWindow], modelNames: [String]? = nil) {
        self.name = name
        self.windows = windows
        self.modelNames = modelNames
    }
}

public enum SnapshotStatus: String, Codable {
    case ok
    case stale        // 数据过期（展示旧数据）
    case authRequired // 需要用户去原 App 重新登录
    case unavailable  // 读不到（文件缺失 / 格式变化）
    case error        // 网络或其它错误
}

public struct ProviderQuotaSnapshot: Codable {
    public let provider: Provider
    public let windows: [QuotaWindow]
    /// Separate from per-model windows; nil for older caches or sources without a group summary.
    public let quotaGroups: [QuotaGroup]?
    public let fetchedAt: Date
    public let status: SnapshotStatus
    public let source: String
    /// 给 UI 的人类可读提示（不含任何敏感信息）
    public let note: String?

    public init(
        provider: Provider,
        windows: [QuotaWindow],
        fetchedAt: Date,
        status: SnapshotStatus,
        source: String,
        note: String? = nil,
        quotaGroups: [QuotaGroup]? = nil
    ) {
        self.provider = provider
        self.windows = windows
        self.quotaGroups = quotaGroups
        self.fetchedAt = fetchedAt
        self.status = status
        self.source = source
        self.note = note
    }

    /// 取某窗口已用百分比，找不到返回 nil
    public func usedPercent(for windowName: String) -> Double? {
        windows.first(where: { $0.name == windowName })?.usedPercent
    }

    /// 取某窗口剩余百分比（100 - 已用），找不到返回 nil
    public func remainingPercent(for windowName: String) -> Double? {
        usedPercent(for: windowName).map { max(0, 100 - $0) }
    }

    /// 本次获取失败时沿用上次有数值的窗口，同时保留真实的数据时间和失败状态。
    public func preservingAvailableData(from previous: ProviderQuotaSnapshot?) -> ProviderQuotaSnapshot {
        guard status != .ok, windows.isEmpty, let previous, previous.provider == provider,
              !previous.windows.isEmpty else { return self }
        let detail = note.map { "；\($0)" } ?? ""
        return ProviderQuotaSnapshot(
            provider: provider,
            windows: previous.windows,
            fetchedAt: previous.fetchedAt,
            status: status,
            source: source,
            note: "显示上次获取的数据\(detail)",
            quotaGroups: previous.quotaGroups
        )
    }
}
