import Foundation

/// 支持的额度来源。
public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude
    case codex
    case gemini
    case antigravity
    case grokBot
    case muse
    case workBuddy
    case qoder // Legacy cache decoding only; never queried or displayed by the monitor.
    case qwenWork

    /// Active monitor sources; legacy cases remain decodable for existing caches.
    public static let monitored: [Provider] = [.codex, .gemini, .antigravity, .grokBot, .muse, .workBuddy, .qwenWork]
    /// Task metadata sources are independent of quota/account integrations.
    public static let taskProviders: [Provider] = [.codex, .claude, .gemini, .antigravity, .workBuddy]

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .antigravity: return "Antigravity"
        case .grokBot: return "Grok Bot"
        case .muse: return "Muse"
        case .workBuddy: return "WorkBuddy"
        case .qoder: return "Qoder CN"
        case .qwenWork: return "千问办公"
        }
    }

    public var primaryWindowName: String {
        if self == .antigravity { return "模型额度" }
        if self == .workBuddy || self == .qwenWork { return "积分" }
        return (self == .grokBot || self == .muse) ? "周额度" : "5小时"
    }
}
