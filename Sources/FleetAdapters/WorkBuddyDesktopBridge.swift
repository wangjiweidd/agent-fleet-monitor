import Foundation
import CryptoKit
import Darwin

/// WorkBuddy's authenticated local request broker. Credentials remain inside WorkBuddy.
/// One connection is retained for the whole claim operation; account changes revoke it.
final class WorkBuddyDesktopBridge: @unchecked Sendable {
    enum Failure: Error { case notRunning, untrusted, authentication, protocolChanged, connection }
    struct Response: Sendable { let status: Int; let headers: [String: String]; let data: Data }
    private var descriptor: Int32 = -1
    private var buffered = Data()
    private var nextID = 1
    private var channel = ""
    private let lock = NSLock()
    private static let maxFrame = 1_000_000

    init(descriptorFile: URL? = nil) throws {
        let file = (descriptorFile ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".workbuddy/wbipc/endpoint.json")).path
        guard FileManager.default.fileExists(atPath: file) else { throw Failure.notRunning }
        try Self.validate(path: (file as NSString).deletingLastPathComponent, kind: S_IFDIR, mode: 0o700)
        try Self.validate(path: file, kind: S_IFREG, mode: 0o600)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)), data.count < 4096,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let endpoint = root["endpoint"] as? String, endpoint.hasPrefix("/"),
              !endpoint.contains("\0"), let ticket = root["ticket"] as? String,
              (32...128).contains(ticket.utf8.count),
              endpoint.range(of: #"/wbipc/b-[0-9a-f]+\.sock$"#, options: .regularExpression) != nil else {
            throw Failure.untrusted
        }
        try Self.validate(path: (endpoint as NSString).deletingLastPathComponent, kind: S_IFDIR, mode: 0o700)
        try Self.validate(path: endpoint, kind: S_IFSOCK, mode: 0o600)
        // Normal broker ticket authentication; no native credential decryption or export.
        do {
            descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw Failure.connection }
            var timeout = timeval(tv_sec: 25, tv_usec: 0)
            guard setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
                  setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else {
                throw Failure.connection
            }
            var noSignal: Int32 = 1
            _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout.size(ofValue: noSignal)))
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(endpoint.utf8) + [0]
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.untrusted }
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else { throw Failure.notRunning }
            // Verify the socket peer is this macOS user as well as the filesystem owner.
            var uid: uid_t = 0; var gid: gid_t = 0
            guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid() else { throw Failure.untrusted }
            let nonce = UUID().uuidString
            let ticketID = SHA256.hash(data: Data(ticket.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
            try send(["type": "session_hello", "protocol_min": 1, "protocol_max": 1,
                      "ticket_id": String(ticketID), "client_nonce": nonce,
                      "client": ["kind": "quota-monitor", "id": "agent-fleet", "version": "1"]])
            let challenge = try receive()
            guard challenge["type"] as? String == "session_challenge", challenge["protocol"] as? Int == 1,
                  let serverNonce = challenge["server_nonce"] as? String, (1...128).contains(serverNonce.count),
                  let serverProof = challenge["server_proof"] as? String else { throw Failure.authentication }
            let transcript = Self.transcript(side: "wbipc-s", endpoint: endpoint, nonce: nonce, serverNonce: serverNonce)
            guard let signature = Self.base64URL(serverProof),
                  HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: transcript,
                                                        using: SymmetricKey(data: Data(ticket.utf8))) else { throw Failure.authentication }
            let proof = HMAC<SHA256>.authenticationCode(
                for: Self.transcript(side: "wbipc-c", endpoint: endpoint, nonce: nonce, serverNonce: serverNonce),
                using: SymmetricKey(data: Data(ticket.utf8)))
            try send(["type": "session_prove", "client_proof": Data(proof).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")])
            let ack = try receive()
            guard ack["type"] as? String == "session_hello_ack", ack["protocol"] as? Int == 1,
                  (ack["pipes"] as? [String])?.contains("wb.request") == true else { throw Failure.notRunning }
            let pipe = try rpc(method: "broker/GetPipe", params: ["pipe": "wb.request"])
            guard let name = pipe["channel"] as? String, name == "c:wb.request",
                  (pipe["methods"] as? [String])?.contains("http.fetch") == true else { throw Failure.protocolChanged }
            channel = name
        } catch {
            if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
            throw error
        }
    }
    deinit { if descriptor >= 0 { Darwin.close(descriptor) } }

    func request(_ path: String) throws -> Response {
        // The adapter can only reach these three endpoints. Refresh calls never reach the write endpoint.
        guard ["/billing/meter/get-user-resource-summary", "/v2/billing/meter/checkin-activity-status",
               "/v2/billing/meter/daily-checkin"].contains(path) else { throw Failure.untrusted }
        lock.lock(); defer { lock.unlock() }
        let result = try rpc(method: channel + "/http.fetch", params: [
            "method": "POST", "path": path, "body_b64": "e30=",
            "headers": ["content-type": "application/json", "accept": "application/json"]], mode: "call")
        guard let status = result["status"] as? Int, (100...599).contains(status),
              let encoded = result["body_b64"] as? String, encoded.utf8.count < Self.maxFrame,
              let data = Data(base64Encoded: encoded), data.count <= 655_360,
              let headers = result["headers"] as? [String: String] else { throw Failure.protocolChanged }
        return Response(status: status, headers: headers, data: data)
    }
    private func rpc(method: String, params: [String: Any], mode: String? = nil) throws -> [String: Any] {
        let id = nextID; nextID += 1
        var request: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        if let mode { request["mode"] = mode }
        try send(request)
        let response = try receive()
        if response["type"] as? String == "pipe_revoked" { throw Failure.authentication }
        guard response["id"] as? Int == id else { throw Failure.protocolChanged }
        if let error = response["error"] as? [String: Any] {
            switch error["code"] as? String {
            case "E_NOT_CONNECTED": throw Failure.notRunning
            case "E_REVOKED": throw Failure.authentication
            case "E_UPSTREAM", "E_TIMEOUT": throw Failure.connection
            default: throw Failure.protocolChanged
            }
        }
        guard let result = response["result"] as? [String: Any] else { throw Failure.protocolChanged }
        return result
    }
    private func send(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.send(descriptor, raw.baseAddress!.advanced(by: offset), raw.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.connection }; offset += count
            }
        }
    }
    private func receive() throws -> [String: Any] {
        while true {
            if let newline = buffered.firstIndex(of: 10) {
                let frame = buffered.prefix(upTo: newline)
                guard frame.count <= Self.maxFrame,
                      let object = try? JSONSerialization.jsonObject(with: frame) as? [String: Any] else { throw Failure.protocolChanged }
                buffered.removeSubrange(...newline)
                return object
            }
            guard buffered.count <= Self.maxFrame else { throw Failure.protocolChanged }
            var chunk = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.recv(descriptor, &chunk, chunk.count, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Failure.connection }
            buffered.append(contentsOf: chunk.prefix(count))
        }
    }
    private static func validate(path: String, kind: mode_t, mode: mode_t) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Failure.notRunning }
        guard info.st_uid == getuid(), info.st_mode & S_IFMT == kind, info.st_mode & 0o777 == mode else { throw Failure.untrusted }
    }
    private static func transcript(side: String, endpoint: String, nonce: String, serverNonce: String) -> Data {
        var data = Data()
        for value in [side, "1", endpoint, nonce, serverNonce] {
            let bytes = Data(value.utf8); var length = UInt32(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }; data.append(bytes)
        }
        return data
    }
    private static func base64URL(_ value: String) -> Data? {
        var value = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value)
    }
}
