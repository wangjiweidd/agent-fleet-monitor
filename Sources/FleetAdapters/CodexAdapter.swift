import Foundation
import FleetCore

/// Codex App：~/.codex/auth.json 的 OAuth token + 内部用量接口。
/// 接口：GET https://chatgpt.com/backend-api/wham/usage（纯只读，社区确认轮询不消耗额度）
/// token 只驻留内存，绝不打印、绝不写日志。
public struct CodexAdapter: QuotaAdapter {
    public let provider: Provider = .codex
    public let sourceDescription = "api-undocumented"

    private static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    private let authURL: URL
    private let injectedSession: URLSession?

    public init(authURL: URL? = nil, session: URLSession? = nil) {
        if let authURL {
            self.authURL = authURL
        } else {
            self.authURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/auth.json")
        }
        injectedSession = session
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        let now = Date()
        func snap(
            _ status: SnapshotStatus,
            windows: [QuotaWindow] = [],
            note: String? = nil
        ) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(
                provider: .codex, windows: windows, fetchedAt: now,
                status: status, source: sourceDescription, note: note
            )
        }
        guard let token = Self.readToken(from: authURL), !token.isEmpty else {
            return snap(.authRequired, note: "去 Codex App 重新登录")
        }
        let session = injectedSession ?? QuotaNetwork.session()
        defer { if injectedSession == nil { session.finishTasksAndInvalidate() } }
        var request = URLRequest(url: Self.usageURL, timeoutInterval: 15)
        request.httpMethod = "GET"
        // 注意：永远不要打印 request（header 里有 token）
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data: Data
        let http: HTTPURLResponse
        do {
            let (d, r) = try await session.data(for: request)
            data = d
            guard let h = r as? HTTPURLResponse else {
                return snap(.error, note: "网络返回异常")
            }
            http = h
        } catch {
            return snap(.error, note: QuotaNetwork.failureNote(error))
        }

        switch http.statusCode {
        case 200:
            break
        case 401:
            return snap(.authRequired, note: "登录已失效，去 Codex App 重新登录")
        case 403:
            // 403 可能是风控或接口拒绝，不等于退出登录。
            return snap(.error, note: "用量请求被拒绝（HTTP 403），稍后自动重试")
        case 429:
            return snap(.stale, note: "被限流，稍后自动重试")
        default:
            return snap(.error, note: "接口返回 \(http.statusCode)")
        }

        guard let windows = Self.parse(data: data), !windows.isEmpty else {
            return snap(.error, note: "接口格式变化，等待适配")
        }
        return snap(.ok, windows: windows.map {
            QuotaWindow(name: $0.name, usedPercent: $0.usedPercent, resetsAt: $0.resetsAt)
        })
    }

    /// 从 auth.json 读 access token。结构防御性处理（可能包在 tokens 下，也可能是平铺）。
    /// 返回的 token 只在内存里用，调用方不得打印。
    static func readToken(from url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let json = JSONHelpers.dictionary(from: data) else { return nil }
        if let tokens = json["tokens"] as? [String: Any],
           let t = tokens["access_token"] as? String, !t.isEmpty {
            return t
        }
        if let t = json["access_token"] as? String, !t.isEmpty {
            return t
        }
        return nil
    }

    struct ParsedWindow {
        let name: String
        let usedPercent: Double?
        let resetsAt: Date?
    }

    /// 纯函数：解析 wham/usage。窗口识别只看 limit_window_seconds：
    /// 18000 → 5小时，604800 → 周（primary/secondary 字段名会漂移，不能写死）。
    static func parse(data: Data) -> [ParsedWindow]? {
        guard let json = JSONHelpers.dictionary(from: data),
              let rateLimit = json["rate_limit"] as? [String: Any] else { return nil }
        var candidates: [[String: Any]] = []
        for key in ["primary_window", "secondary_window"] {
            if let w = rateLimit[key] as? [String: Any] { candidates.append(w) }
        }
        if let arr = rateLimit["windows"] as? [[String: Any]] {
            candidates.append(contentsOf: arr)
        }
        var out: [ParsedWindow] = []
        for w in candidates {
            guard let secs = JSONHelpers.number(w["limit_window_seconds"]) else { continue }
            let name: String
            switch secs {
            case 18000: name = "5小时"
            case 604800: name = "周"
            default: name = "\(Int(secs / 3600))小时"
            }
            let used = JSONHelpers.number(w["used_percent"])
            let resetsAt = JSONHelpers.number(w["reset_at"]).map { Date(timeIntervalSince1970: $0) }
            out.append(ParsedWindow(name: name, usedPercent: used, resetsAt: resetsAt))
        }
        return out.isEmpty ? nil : out
    }
}
