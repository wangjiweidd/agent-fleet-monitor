import Foundation
import Security
import LocalAuthentication
import SQLite3

/// Read only Claude App's existing web session. Never log in, renew OAuth, or write cookies.
enum ClaudeDesktopSession {
    enum Failure: Error { case keychain, database, signedOut }
    static let cookiesURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/Cookies")
    static var isConfigured: Bool { FileManager.default.fileExists(atPath: cookiesURL.path) }

    static func password(prompt: Bool) -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = !prompt
        context.localizedReason = "允许 Agent Fleet Monitor 只读 Claude App 的会话以查询额度"
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Safe Storage", kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne, kSecUseAuthenticationContext as String: context]
        if !prompt { query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }

    static func read() throws -> (cookie: String, organization: UUID) {
        guard let password = password(prompt: false) else { throw Failure.keychain }
        var db: OpaquePointer?
        guard sqlite3_open_v2(cookiesURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db); throw Failure.database
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)
        var meta: OpaquePointer?
        var version = 0
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='version'", -1, &meta, nil) == SQLITE_OK,
           sqlite3_step(meta) == SQLITE_ROW, let bytes = sqlite3_column_text(meta, 0) {
            version = Int(String(cString: bytes)) ?? 0
        }
        sqlite3_finalize(meta)
        guard version > 0 else { throw Failure.database }
        var stmt: OpaquePointer?
        let sql = "SELECT host_key,name,encrypted_value FROM cookies WHERE host_key IN ('.claude.ai','claude.ai') AND path='/' AND (expires_utc = 0 OR expires_utc > (strftime('%s','now')+11644473600)*1000000)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(stmt) }
        var cookies: [String: String] = [:]
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            let host = String(cString: sqlite3_column_text(stmt, 0))
            let name = String(cString: sqlite3_column_text(stmt, 1))
            let count = Int(sqlite3_column_bytes(stmt, 2))
            if count > 3, let bytes = sqlite3_column_blob(stmt, 2),
               let value = ChromiumCookieCipher.decrypt(Data(bytes: bytes, count: count), host: host,
                                                       version: version, password: password) {
                cookies[name] = value
            }
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw Failure.database }
        guard cookies["sessionKey"] != nil || cookies["sessionKeyV3"] != nil,
              let organization = cookies["lastActiveOrg"].flatMap(UUID.init(uuidString:)) else { throw Failure.signedOut }
        return (cookies.keys.sorted().compactMap { name in cookies[name].map { name + "=" + $0 } }.joined(separator: "; "), organization)
    }
}
