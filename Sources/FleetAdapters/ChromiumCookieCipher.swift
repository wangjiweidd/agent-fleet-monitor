import Foundation
import CommonCrypto

enum ChromiumCookieCipher {
    /// Chromium OSCrypt macOS v10; schema 24+ binds each value to its host digest.
    static func decrypt(_ data: Data, host: String, version: Int, password: Data) -> String? {
        guard data.starts(with: Data("v10".utf8)), data.count > 3 else { return nil }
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
        let ciphertext = Data(data.dropFirst(3))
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
        var plain = Data(plaintext.prefix(count))
        if version >= 24 {
            let hostData = Data(host.utf8)
            var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
            _ = digest.withUnsafeMutableBytes { digestBytes in
                hostData.withUnsafeBytes { hostBytes in
                    CC_SHA256(hostBytes.baseAddress, CC_LONG(hostData.count),
                              digestBytes.baseAddress?.assumingMemoryBound(to: UInt8.self))
                }
            }
            guard plain.starts(with: digest) else { return nil }
            plain = Data(plain.dropFirst(digest.count))
        }
        guard let value = String(data: plain, encoding: .utf8),
              !value.contains("\n"), !value.contains("\r"), !value.contains(";") else { return nil }
        return value
    }
}
