import CryptoKit
import Foundation

public enum GeminiDesktopError: Error {
    case helperMissing, keychain, notSignedIn, format
}

/// The helper alone can display a Keychain dialog, and only for an explicit connection.
enum GeminiKeychainBridge {
    static func read(authorize: Bool = false) async throws -> Data {
        try await Task.detached {
            let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
                .deletingLastPathComponent().appendingPathComponent("fleet-gemini-keychain")
            guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw GeminiDesktopError.helperMissing
            }
            let process = Process(), output = Pipe()
            process.executableURL = executable
            process.arguments = authorize ? ["--pipe", "--authorize"] : ["--pipe"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (authorize ? 120 : 8), execute: timeout)
            process.waitUntilExit()
            timeout.cancel()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            guard data.count <= 16_384,
                  let json = JSONHelpers.dictionary(from: data),
                  let status = json["status"] as? Int else { throw GeminiDesktopError.keychain }
            guard status == 0 else { throw GeminiDesktopError.keychain }
            guard let encoded = json["keys"] as? String,
                  let keys = Data(base64Encoded: encoded), !keys.isEmpty else { throw GeminiDesktopError.format }
            return keys
        }.value
    }
}

enum GeminiDesktopSession {
    static let usageScope = "https://www.googleapis.com/auth/assistant"
    struct Credentials {
        let accountID: String
        let clientID: String
        let clientSecret: String
        let refreshToken: String
        let fingerprint: Data
    }

    static func read(directory: URL, keys: Data, clientSecretReader: (String) throws -> String) throws -> Credentials {
        let configURL = directory.appendingPathComponent("account_config")
        guard let config = try? Data(contentsOf: configURL) else { throw GeminiDesktopError.notSignedIn }
        let alias = try currentAlias(config)
        let authURL = directory.appendingPathComponent("Data/\(alias)/auth")
        guard let encrypted = try? Data(contentsOf: authURL) else { throw GeminiDesktopError.notSignedIn }
        let plain = try decrypt(encrypted, keys: keys)
        let credential = try GeminiWire.fields(plain)
        guard let account = GeminiWire.string(credential, 1), !account.isEmpty,
              let refresh = GeminiWire.string(credential, 4), !refresh.isEmpty,
              let idToken = GeminiWire.string(credential, 8),
              let scopes = GeminiWire.string(credential, 3),
              scopes.split(separator: " ").contains(Substring(usageScope)),
              let claims = jwtClaims(idToken), claims["sub"] as? String == account,
              let client = claims["aud"] as? String, client.hasSuffix(".apps.googleusercontent.com")
        else { throw GeminiDesktopError.format }
        let secret = try clientSecretReader(client)
        guard !secret.isEmpty else { throw GeminiDesktopError.format }
        return Credentials(accountID: account, clientID: client, clientSecret: secret, refreshToken: refresh,
                           fingerprint: Data(SHA256.hash(data: plain)))
    }

    static func currentAlias(_ config: Data) throws -> String {
        let fields = try GeminiWire.fields(config)
        guard let alias = GeminiWire.string(fields, 4), !alias.isEmpty, alias.count <= 64,
              alias.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { throw GeminiDesktopError.format }
        let registered = try fields.filter { $0.number == 6 && $0.wire == 2 }.map { try GeminiWire.fields($0.bytes) }
        guard registered.contains(where: { GeminiWire.string($0, 1) == alias }) else { throw GeminiDesktopError.format }
        return alias
    }

    static func decrypt(_ encrypted: Data, keys: Data) throws -> Data {
        let file = Array(encrypted)
        guard file.count >= 12, file.count <= 1_048_576,
              Array(file.prefix(8)) == [0x2e, 0xba, 0xfe, 0xca, 0x2e, 0xba, 0xfe, 0xca]
        else { throw GeminiDesktopError.format }
        let length = Int(file[8]) | Int(file[9]) << 8 | Int(file[10]) << 16 | Int(file[11]) << 24
        guard length > 0, length <= file.count - 28 else { throw GeminiDesktopError.format }
        let preamble = try GeminiWire.fields(Data(file[12..<12 + length]))
        guard let id = GeminiWire.integer(preamble, 1), let version = GeminiWire.integer(preamble, 2),
              GeminiWire.integer(preamble, 3) == 1,
              let nonce = GeminiWire.bytes(preamble, 4), nonce.count == 12,
              GeminiWire.integer(preamble, 5) == UInt64(file.count - 12 - length)
        else { throw GeminiDesktopError.format }
        let store = try GeminiWire.fields(keys)
        guard GeminiWire.integer(store, 1) == 3_735_928_558 else { throw GeminiDesktopError.format }
        let entries = try store.filter { $0.number == 2 && $0.wire == 2 }.map { try GeminiWire.fields($0.bytes) }
        let matches = entries.filter { GeminiWire.integer($0, 1) == id && GeminiWire.integer($0, 2) == version }
        guard matches.count == 1, let key = GeminiWire.bytes(matches[0], 4), key.count == 32
        else { throw GeminiDesktopError.format }
        let payload = Data(file[(12 + length)...])
        do {
            let sealed = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                             ciphertext: payload.dropLast(16), tag: payload.suffix(16))
            return try AES.GCM.open(sealed, using: SymmetricKey(data: key))
        } catch { throw GeminiDesktopError.format }
    }

    private static func jwtClaims(_ value: String) -> [String: Any]? {
        let parts = value.split(separator: ".")
        guard parts.count == 3 else { return nil }
        let part = String(parts[1]), padded = part.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - part.count % 4) % 4)
        guard let data = Data(base64Encoded: padded) else { return nil }
        return JSONHelpers.dictionary(from: data)
    }
}
