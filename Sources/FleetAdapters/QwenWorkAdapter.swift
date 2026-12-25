import Foundation
import Security
import LocalAuthentication
import CommonCrypto
import FleetCore

/// 千问办公 CN 当前桌面会话。只读 auth-v2.dat，不续期或回写任何凭据。
public actor QwenWorkAdapter: DailyCreditAdapter {
    public nonisolated let provider: Provider = .qwenWork
    public nonisolated let sourceDescription = "qwenwork-desktop-quota"
    private static let usageURL = URL(string: "https://gateway.qwenwork.cn/api/v1/adapter/user/account-context?include=user,plan,quota")!
    private let authURL: URL
    private let session: URLSession
    private let passwordReader: @Sendable () -> Data?
    private var retryAt = Date.distantPast

    public init(authURL: URL? = nil, session: URLSession? = nil,
                passwordReader: (@Sendable () -> Data?)? = nil) {
        self.authURL = authURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/QwenWorkCN/auth-v2.dat")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 30
        self.session = session ?? URLSession(configuration: configuration, delegate: QwenWorkNoRedirect(), delegateQueue: nil)
        self.passwordReader = passwordReader ?? { Self.safeStoragePassword(prompt: false) }
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        func snapshot(_ status: SnapshotStatus, _ note: String, windows: [QuotaWindow] = []) -> ProviderQuotaSnapshot {
            .init(provider: .qwenWork, windows: windows, fetchedAt: Date(), status: status,
                  source: sourceDescription, note: note)
        }
        guard Date() >= retryAt else { return snapshot(.stale, "千问办公请求限流，冷却后自动重试") }
        let credential: Credential
        do {
            let encrypted: Data
            do { encrypted = try Data(contentsOf: authURL) }
            catch {
                return snapshot(FileManager.default.fileExists(atPath: authURL.path) ? .unavailable : .authRequired,
                                FileManager.default.fileExists(atPath: authURL.path) ? "千问办公登录文件暂不可读" : "请先打开千问办公并登录")
            }
            guard let password = passwordReader() else {
                return snapshot(.authRequired, "请在设置中连接千问办公，授权钥匙串访问；锁定时需先解锁")
            }
            guard let data = Self.decrypt(encrypted, password: password) else { throw SessionFailure.format }
            credential = try Self.parseCredential(data)
        } catch SessionFailure.expired {
            return snapshot(.authRequired, "千问办公登录已过期，请在千问办公中刷新登录")
        } catch SessionFailure.inactive {
            return snapshot(.authRequired, "千问办公当前会话尚未就绪，请检查客户端登录")
        } catch {
            return snapshot(.unavailable, "千问办公登录格式变化或当前账号类型尚未适配")
        }

        var request = URLRequest(url: Self.usageURL, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(credential.token)", forHTTPHeaderField: "Authorization")
        request.setValue("qoderwork/2.7.1", forHTTPHeaderField: "User-Agent") // Current official desktop wire identifier.
        request.setValue(credential.isBusiness ? "biz" : "c", forHTTPHeaderField: "X-QwenWork-App-Mode")
        request.setValue("darwin", forHTTPHeaderField: "X-QwenWork-Platform")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url?.host == Self.usageURL.host else {
                return snapshot(.error, "千问办公额度响应异常")
            }
            switch http.statusCode {
            case 401: return snapshot(.authRequired, "千问办公账号验证未通过，请检查客户端登录")
            case 403: return snapshot(.error, "千问办公额度请求被拒绝（HTTP 403），稍后自动重试")
            case 429:
                retryAt = Date().addingTimeInterval(Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After")))
                return snapshot(.stale, "千问办公请求限流，冷却后自动重试")
            case 200: break
            default: return snapshot(.error, "千问办公额度暂不可读（HTTP \(http.statusCode)）")
            }
            guard let values = Self.parse(data, credential: credential) else {
                return snapshot(.unavailable, "千问办公额度格式变化或账号不匹配，稍后重试")
            }
            return snapshot(.ok, "来自千问办公当前账号积分余额", windows: [
                .init(name: "积分", usedPercent: values.usedPercent, resetsAt: nil, remainingAmountText: values.remainingText)
            ])
        } catch { return snapshot(.error, "千问办公网络请求失败，稍后自动重试") }
    }

    public struct Credential: Sendable {
        public let token: String
        public let userID: String
        public let isBusiness: Bool
    }
    private enum SessionFailure: Error { case format, expired, inactive }

    /// Bind only the current CN browser session; never fall back to auth.dat, Qoder, PAT or other origins.
    public nonisolated static func parseCredential(_ data: Data, now: Date = Date()) throws -> Credential {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              number(root["schemaVersion"]) == 3, root["loginMethod"] as? String == "browser",
              root["authRealm"] as? String == "standard", root["refreshStrategy"] as? String == "oauth_web_identity",
              let endpoints = root["endpoints"] as? [String: Any],
              endpoints["protocol"] as? String == "native-oauth-iam-business",
              endpoints["apiOrigin"] as? String == "https://gateway.qwenwork.cn",
              endpoints["webIdentityApiOrigin"] as? String == "https://qwenwork.cn",
              let token = root["token"] as? String, !token.isEmpty,
              !token.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let user = root["user"] as? [String: Any], let id = user["id"] as? String, !id.isEmpty,
              let isBusiness = boolean(user["isBiz"]),
              !isBusiness || ((user["orgId"] as? String)?.isEmpty == false && (user["teamId"] as? String)?.isEmpty == false),
              let expiryText = root["expiresAt"] as? String, let expiry = isoDate(expiryText),
              let current = root["webIdentitySession"] as? [String: Any] else { throw SessionFailure.format }
        guard current["phase"] as? String == "active" else { throw SessionFailure.inactive }
        guard expiry > now else { throw SessionFailure.expired }
        return Credential(token: token, userID: id, isBusiness: isBusiness)
    }

    public struct Values {
        public let usedPercent: Double?
        public let remainingText: String
    }
    public nonisolated static func parse(_ data: Data, credential: Credential) -> Values? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? String == "ok", let body = root["data"] as? [String: Any],
              let user = body["user"] as? [String: Any], user["id"] as? String == credential.userID,
              boolean(user["is_biz"] ?? user["isBiz"]) == credential.isBusiness,
              let quota = body["quota"] as? [String: Any], let remaining = number(quota["remaining"]), remaining >= 0 else { return nil }
        let total = number(quota["total"]), used = number(quota["used"])
        for key in ["total", "used"] {
            if let value = quota[key], !(value is NSNull), number(value).map({ $0 >= 0 }) != true { return nil }
        }
        let percent = total.flatMap { t in used.flatMap { u in t > 0 ? min(1, u / t) * 100 : nil } }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.maximumFractionDigits = 16
        guard let text = formatter.string(from: NSNumber(value: remaining)) else { return nil }
        return Values(usedPercent: percent, remainingText: text)
    }

    private nonisolated static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
    private nonisolated static func boolean(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
    private nonisolated static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    private nonisolated static func retryDelay(_ text: String?) -> TimeInterval {
        if let text, let delay = Double(text), delay.isFinite, delay >= 0 { return delay }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        if let text, let date = formatter.date(from: text) { return max(0, date.timeIntervalSinceNow) }
        return 60
    }

    // The installed 2.7.1 CN client has no working read-only daily claim status endpoint (HTTP 404).
    // Keep the card state explicit, without calling its notice mutation or any legacy Qoder campaign.
    public func dailyCreditStatus() async -> DailyCreditStatus {
        .init(.unavailable, note: "每日积分请在千问办公中查看")
    }
    public func claimDailyCredit() async -> DailyCreditStatus { await dailyCreditStatus() }

    public static func authorizeAccess() async -> Bool {
        await Task.detached { safeStoragePassword(prompt: true) != nil }.value
    }
    private static func safeStoragePassword(prompt: Bool) -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = !prompt
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "QwenWorkCN Safe Storage",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Electron safeStorage on macOS: "v10" + AES-128-CBC, PBKDF2-SHA1 key, space-filled IV.
    private static func decrypt(_ encrypted: Data, password: Data) -> Data? {
        guard encrypted.starts(with: Data("v10".utf8)), encrypted.count > 3 else { return nil }
        let salt = Data("saltysalt".utf8)
        var key = Data(count: 16)
        let derived = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), password.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                        keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), 16)
                }
            }
        }
        guard derived == kCCSuccess else { return nil }
        let ciphertext = Data(encrypted.dropFirst(3))
        let iv = Data(repeating: 0x20, count: 16)
        var plaintext = Data(count: ciphertext.count + 16)
        var count = 0
        let capacity = plaintext.count
        let status = plaintext.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    ciphertext.withUnsafeBytes { input in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, 16, ivBytes.baseAddress, input.baseAddress, ciphertext.count,
                            output.baseAddress, capacity, &count)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return plaintext.prefix(count)
    }
}

private final class QwenWorkNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
