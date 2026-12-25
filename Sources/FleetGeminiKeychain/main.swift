import Foundation
import Security

// Isolate the legacy Keychain interaction switch from other adapters.
// stdout is an internal pipe; the monitor never logs this credential payload.
guard CommandLine.arguments.contains("--pipe"), isatty(STDOUT_FILENO) == 0 else { exit(64) }
let authorize = CommandLine.arguments.contains("--authorize")
SecKeychainSetUserInteractionAllowed(authorize)
var result: CFTypeRef?
let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "Gemini Safe Storage",
    kSecAttrAccount as String: "Gemini Keys",
    kSecReturnData as String: true,
    kSecMatchLimit as String: kSecMatchLimitOne,
]
let status = SecItemCopyMatching(query as CFDictionary, &result)
var response: [String: Any] = ["status": status]
if status == errSecSuccess, let data = result as? Data {
    response["keys"] = data.base64EncodedString()
}
if let data = try? JSONSerialization.data(withJSONObject: response) {
    FileHandle.standardOutput.write(data)
}
