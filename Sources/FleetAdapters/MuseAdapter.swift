import Foundation
import FleetCore

/// The native client session is not yet externally readable. Web is an explicit optional fallback.
public struct MuseAdapter: QuotaAdapter {
    public let provider: Provider = .muse
    public var sourceDescription: String {
        UserDefaults.standard.bool(forKey: "museUseWebSession") ? "muse-subscription-api" : "muse-desktop-pending"
    }
    public init() {}
    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        guard UserDefaults.standard.bool(forKey: "museUseWebSession") else {
            return ProviderQuotaSnapshot(provider: .muse, windows: [], fetchedAt: Date(), status: .unavailable,
                source: "muse-desktop-pending", note: "Muse 客户端用量尚未接入")
        }
        return await MuseSubscriptionUsage.shared.fetchSnapshot()
    }
    public static func subscriptionActionID(in source: String) -> String? { MuseActionDiscovery.actionID(in: source) }
    public static func frontendAssetPaths(in source: String) -> [String] { MuseActionDiscovery.assetPaths(in: source) }
    public static func parseResponse(_ data: Data) -> [QuotaWindow]? {
        MuseSubscriptionUsage.parseResponse(data)
    }
    public static func authorizeAccess() async -> Bool {
        await Task.detached { MuseChromeSession.password(prompt: true) != nil }.value
    }
    public static func remainingTokens(inFragments fragments: [String]) -> String? {
        remainingTokens(in: fragments.joined(separator: " "))
    }

    public static func remainingTokens(in text: String) -> String? {
        // Only interpret the extra allowance row, never infer a token amount from percentages.
        guard text.contains("额外的使用额度") || text.lowercased().contains("additional usage") else { return nil }
        let patterns = [
            #"剩余\s*([0-9][0-9,，]*(?:\.[0-9]+)?)\s*(万亿|亿|万)?\s*(?:个\s*)?(?:词元|tokens?)"#,
            #"remaining\s*:?\s*([0-9][0-9,]*(?:\.[0-9]+)?)\s*(trillion|billion|million|[kmbt])?\s*tokens?"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let numberRange = Range(match.range(at: 1), in: text) else { continue }
            let number = String(text[numberRange]).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "，", with: "")
            guard let value = Double(number), value.isFinite, value >= 0 else { continue }
            let unit = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
            return number + (unit.isEmpty ? "" : " " + unit) + " token"
        }
        return nil
    }

    public static func validPercent(_ value: Double) -> Double? {
        value.isFinite && (0...100).contains(value) ? value : nil
    }

    public static func isWeeklyPlan(_ label: String) -> Bool {
        let value = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains("额外") && !value.contains("additional") && !value.contains("extra") else { return false }
        return ["免费版", "free", "pro", "plus", "premium", "专业版"].contains(value)
    }

}
