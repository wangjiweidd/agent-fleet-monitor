#!/usr/bin/env python3
"""Offline Gemini bundled OAuth reader checks; generated values only, no App/keychain access."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = r'''import Foundation
enum GeminiDesktopError: Error { case format }

struct GeminiOAuthClientChecks {
    private func rejects(_ operation: @autoclosure () throws -> String) {
        do { _ = try operation(); fatalError("Malformed bundled configuration accepted") }
        catch GeminiDesktopError.format { }
        catch { fatalError("Unexpected configuration error") }
    }
    private let clientID = "offline-client.apps.googleusercontent.com"
    private let offlineSecret = "GOCSPX-" + String(repeating: "A", count: 28)

    private func put(_ value: UInt64, size: Int, at offset: Int, into data: inout Data) {
        for index in 0..<size { data[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8)) }
    }

    private func decoder(at position: Int, payload: Int, secret: String, into data: inout Data) {
        put(0x52800001 | UInt64(secret.utf8.count << 5), size: 4, at: position - 32, into: &data)
        put(0x90000017, size: 4, at: position - 8, into: &data)
        put(0x910002f7 | UInt64((payload - 32) << 10), size: 4, at: position - 4, into: &data)
        put(0x52800b58, size: 4, at: position, into: &data)
        put(0x3940811a, size: 4, at: position + 8, into: &data)
        put(0x4a180348, size: 4, at: position + 32, into: &data)
        let encoded = Data(secret.utf8.map { $0 ^ 0x5a })
        data.replaceSubrange(payload..<payload + encoded.count, with: encoded)
    }

    private func fixture(scopeOffset: Int? = nil) -> Data {
        var data = Data(repeating: 0, count: 4096)
        put(0xfeedfacf, size: 4, at: 0, into: &data)
        put(0x0100000c, size: 4, at: 4, into: &data)
        put(1, size: 4, at: 16, into: &data)
        put(0x19, size: 4, at: 32, into: &data)
        put(72, size: 4, at: 36, into: &data)
        put(0x100000000, size: 8, at: 56, into: &data)
        put(UInt64(data.count), size: 8, at: 80, into: &data)
        let scope = "https://www.googleapis.com/auth/gemini\0"
        let configuration = Data((clientID + "\0" + (scopeOffset == nil ? scope : "")).utf8)
        data.replaceSubrange(160..<160 + configuration.count, with: configuration)
        if let scopeOffset {
            let bytes = Data(scope.utf8), position = 160 + scopeOffset
            data.replaceSubrange(position..<position + bytes.count, with: bytes)
        }
        decoder(at: 512, payload: 1536, secret: offlineSecret, into: &data)
        return data
    }

    func testReadsOnlyMatchingBundledConfiguration() throws {
        let data = fixture()
        let value = try GeminiOAuthClient.secret(for: clientID, in: data)
        precondition(value == offlineSecret)
        rejects(try GeminiOAuthClient.secret(for: "other-client.apps.googleusercontent.com", in: data))
        let relocated = try GeminiOAuthClient.secret(for: clientID, in: fixture(scopeOffset: 1776))
        precondition(relocated == offlineSecret)
        rejects(try GeminiOAuthClient.secret(for: clientID, in: fixture(scopeOffset: 2200)))
        var duplicate = data
        let bytes = Data((clientID + "\0").utf8)
        duplicate.replaceSubrange(3000..<3000 + bytes.count, with: bytes)
        rejects(try GeminiOAuthClient.secret(for: clientID, in: duplicate))
    }

    func testRejectsTruncatedAndInvalidSegments() {
        let data = fixture()
        for length in [0, 4, 32, 64, 1550] {
            rejects(try GeminiOAuthClient.secret(for: clientID, in: Data(data.prefix(length))))
        }
        for offset in [56, 72, 80] {
            var malformed = data
            put(UInt64.max, size: 8, at: offset, into: &malformed)
            rejects(try GeminiOAuthClient.secret(for: clientID, in: malformed))
        }
    }

    func testRejectsChangedDecoderAndAmbiguousConfiguration() {
        var changed = fixture()
        changed[520] ^= 1
        rejects(try GeminiOAuthClient.secret(for: clientID, in: changed))
        var ambiguous = fixture()
        decoder(at: 768, payload: 2048, secret: "GOCSPX-" + String(repeating: "B", count: 28), into: &ambiguous)
        rejects(try GeminiOAuthClient.secret(for: clientID, in: ambiguous))
    }
}

@main struct Check {
    static func main() throws {
        let checks = GeminiOAuthClientChecks()
        try checks.testReadsOnlyMatchingBundledConfiguration()
        checks.testRejectsTruncatedAndInvalidSegments()
        checks.testRejectsChangedDecoderAndAmbiguousConfiguration()
        print("PASS Gemini bundled OAuth: old/new scope layout, unique client binding, decoder verification, truncation, bounds and ambiguity")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="fleet-gemini-oauth-check-") as directory:
    file = Path(directory) / "Check.swift"
    binary = Path(directory) / "check"
    file.write_text(source)
    subprocess.run(["rtk", "proxy", "swiftc", "-parse-as-library", str(file),
                    str(root / "Sources/FleetAdapters/GeminiOAuthClient.swift"),
                    "-o", str(binary)], check=True)
    subprocess.run(["rtk", "proxy", str(binary)], check=True)
