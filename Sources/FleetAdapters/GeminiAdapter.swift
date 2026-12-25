import FleetCore
import Foundation

/// Gemini desktop account only. Query tokens are kept in memory; source files are never written.
/// Token exchange is an explicit, user-approved exception to the no-refresh rule.
public struct GeminiAdapter: QuotaAdapter {
    public let provider: Provider = .gemini
    public let sourceDescription = "gemini-desktop-usage"
    public static let connectionKey = "geminiDesktopQueryEnabled"
    private let directory: URL
    private let injectedSession: URLSession?
    private let keyReader: () async throws -> Data
    private let clientSecretReader: (String) throws -> String
    private let queryEnabled: Bool?
    private let state = GeminiQueryState()

    public init(directoryURL: URL? = nil, session: URLSession? = nil,
                queryEnabled: Bool? = nil, keyReader: (() async throws -> Data)? = nil,
                clientSecretReader: ((String) throws -> String)? = nil) {
        directory = directoryURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.google.GeminiMacOS")
        injectedSession = session
        self.queryEnabled = queryEnabled
        self.keyReader = keyReader ?? { try await GeminiKeychainBridge.read() }
        self.clientSecretReader = clientSecretReader ?? { try GeminiOAuthClient.secret(for: $0) }
    }

    public static func authorizeAccess() async -> Bool {
        do {
            _ = try await GeminiKeychainBridge.read(authorize: true)
            UserDefaults.standard.set(true, forKey: connectionKey)
            return true
        } catch { return false }
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        func snapshot(_ status: SnapshotStatus, _ note: String? = nil,
                      windows: [QuotaWindow] = []) -> ProviderQuotaSnapshot {
            .init(provider: .gemini, windows: windows, fetchedAt: Date(), status: status,
                  source: sourceDescription, note: note)
        }
        guard queryEnabled ?? UserDefaults.standard.bool(forKey: Self.connectionKey) else {
            return snapshot(.authRequired, "请在设置中连接 Gemini 桌面 App")
        }
        if await state.isCoolingDown() { return snapshot(.stale, "Gemini 查询限流，冷却后自动重试") }
        let session = injectedSession ?? QuotaNetwork.session()
        defer { if injectedSession == nil { session.finishTasksAndInvalidate() } }
        do {
            let keys = try await keyReader()
            let credential = try GeminiDesktopSession.read(directory: directory, keys: keys, clientSecretReader: clientSecretReader)
            let token = try await state.accessToken(for: credential, session: session)
            let metadata = GeminiWire.encodeInteger(4, 21) // ROBINClientType_Macos
                + GeminiWire.encodeBytes(7, Data("zh-CN".utf8))
            var request = URLRequest(url: Self.usageURL, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.httpBody = GeminiWire.encodeBytes(1, metadata)
            request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return snapshot(.error, "Gemini 网络返回异常") }
            switch http.statusCode {
            case 200:
                guard let windows = Self.parseResponse(data), !windows.isEmpty else {
                    return snapshot(.unavailable, "Gemini 额度响应格式变化，等待适配")
                }
                return snapshot(.ok, windows: windows)
            case 401:
                await state.invalidateToken()
                return snapshot(.authRequired, "Gemini 额度请求未通过账号验证，请检查桌面 App 登录")
            case 403: return snapshot(.error, "Gemini 额度请求被拒绝（HTTP 403），稍后自动重试")
            case 429:
                await state.coolDown(Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After")))
                return snapshot(.stale, "Gemini 查询限流，冷却后自动重试")
            default: return snapshot(.error, "Gemini 额度接口返回 \(http.statusCode)")
            }
        } catch let error as GeminiDesktopError {
            switch error {
            case .helperMissing: return snapshot(.unavailable, "Gemini 读取助手缺失，请更新 Agent Fleet")
            case .keychain: return snapshot(.authRequired, "请在设置中连接 Gemini，授权钥匙串访问")
            case .notSignedIn: return snapshot(.authRequired, "请先在 Gemini 桌面 App 登录")
            case .format: return snapshot(.unavailable, "Gemini 桌面登录格式变化，等待适配")
            }
        } catch let error as GeminiTokenError {
            switch error {
            case .invalidLogin: return snapshot(.authRequired, "Gemini 桌面登录已失效，请在原 App 登录")
            case .limited(let delay):
                await state.coolDown(delay)
                return snapshot(.stale, "Gemini 令牌查询限流，冷却后自动重试")
            case .rejected(let code): return snapshot(.error, "Gemini 令牌请求未通过（HTTP \(code)）")
            case .format: return snapshot(.unavailable, "Gemini 令牌响应格式变化，等待适配")
            }
        } catch { return snapshot(.error, "Gemini \(QuotaNetwork.failureNote(error))") }
    }

    static let usageURL = URL(string: "https://robinfrontend-pa.googleapis.com/$rpc/assistant.mobile.robin.RobinService/GetUsageInfo")!

    /// Field numbers/types verified from Gemini App 1.147.5.1526's compiled descriptors.
    public static func parseResponse(_ data: Data) -> [QuotaWindow]? {
        guard let root = try? GeminiWire.fields(data) else { return nil }
        var windows: [QuotaWindow] = []
        for item in root where item.number == 3 && item.wire == 2 {
            guard let usage = try? GeminiWire.fields(item.bytes),
                  let pool = GeminiWire.integer(usage, 1) else { return nil }
            guard pool == 1 || pool == 2 else { continue }
            guard let payload = GeminiWire.bytes(usage, 2), let gxu = try? GeminiWire.fields(payload) else { return nil }
            let percent: Double
            if let field = gxu.first(where: { $0.number == 2 }) {
                guard field.wire == 5, field.bytes.count == 4 else { return nil }
                let bytes = Array(field.bytes)
                let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
                let fraction = Double(Float(bitPattern: bits))
                guard fraction.isFinite, (0...1).contains(fraction) else { return nil }
                percent = fraction * 100
            } else if let remaining = GeminiWire.integer(gxu, 5), let cap = GeminiWire.integer(gxu, 6),
                      cap > 0, remaining <= cap {
                percent = (1 - Double(remaining) / Double(cap)) * 100
            } else { return nil }
            guard percent.isFinite, (0...100).contains(percent) else { return nil }
            var reset: Date?
            if let timestamp = GeminiWire.bytes(gxu, 1) {
                guard let values = try? GeminiWire.fields(timestamp),
                      let seconds = GeminiWire.integer(values, 1), seconds <= 253_402_300_799,
                      (GeminiWire.integer(values, 2) ?? 0) <= 999_999_999 else { return nil }
                reset = Date(timeIntervalSince1970: Double(seconds) + Double(GeminiWire.integer(values, 2) ?? 0) / 1e9)
            }
            let name = pool == 1 ? "5小时" : "周"
            guard !windows.contains(where: { $0.name == name }) else { return nil }
            windows.append(.init(name: name, usedPercent: percent, resetsAt: reset))
        }
        return windows.isEmpty ? nil : windows.sorted { $0.name == "5小时" && $1.name != "5小时" }
    }

    public static func retryDelay(_ value: String?, now: Date = Date()) -> TimeInterval {
        if let value, let seconds = Double(value), seconds.isFinite, seconds >= 0 { return max(60, seconds) }
        if let value {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: value) { return max(60, date.timeIntervalSince(now)) }
        }
        return 60
    }
}

enum GeminiTokenError: Error {
    case invalidLogin, limited(TimeInterval), rejected(Int), format
}

actor GeminiQueryState {
    private struct Token {
        let value: String
        let expires: Date
        let fingerprint: Data
    }
    private var token: Token?
    private var pending: (Data, Task<Token, Error>)?
    private var coolUntil = Date.distantPast
    func isCoolingDown() -> Bool { Date() < coolUntil }
    func coolDown(_ delay: TimeInterval) { coolUntil = Date().addingTimeInterval(delay) }
    func invalidateToken() { token = nil }

    func accessToken(for credential: GeminiDesktopSession.Credentials, session: URLSession) async throws -> String {
        if let token, token.fingerprint == credential.fingerprint, token.expires.timeIntervalSinceNow > 60 { return token.value }
        if let pending, pending.0 == credential.fingerprint { return try await pending.1.value.value }
        let task = Task<Token, Error> {
            var form = URLComponents()
            form.queryItems = [
                URLQueryItem(name: "grant_type", value: "refresh_token"),
                URLQueryItem(name: "client_id", value: credential.clientID),
                URLQueryItem(name: "client_secret", value: credential.clientSecret),
                URLQueryItem(name: "refresh_token", value: credential.refreshToken),
                URLQueryItem(name: "scope", value: GeminiDesktopSession.usageScope),
            ]
            var request = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v4/token")!, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw GeminiTokenError.format }
            let json = JSONHelpers.dictionary(from: data)
            if http.statusCode == 429 { throw GeminiTokenError.limited(GeminiAdapter.retryDelay(http.value(forHTTPHeaderField: "Retry-After"))) }
            guard http.statusCode == 200 else {
                if json?["error"] as? String == "invalid_grant" { throw GeminiTokenError.invalidLogin }
                throw GeminiTokenError.rejected(http.statusCode)
            }
            guard let value = json?["access_token"] as? String, !value.isEmpty,
                  let expires = JSONHelpers.number(json?["expires_in"]), expires.isFinite, expires > 0,
                  !(json?["expires_in"] is Bool) else { throw GeminiTokenError.format }
            return Token(value: value, expires: Date().addingTimeInterval(expires), fingerprint: credential.fingerprint)
        }
        pending = (credential.fingerprint, task)
        do {
            let result = try await task.value
            if pending?.0 == credential.fingerprint { token = result; pending = nil }
            return result.value
        } catch {
            if pending?.0 == credential.fingerprint { pending = nil }
            throw error
        }
    }
}
