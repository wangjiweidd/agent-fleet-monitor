import Darwin
import Foundation

public enum AntigravityReadError: Error {
    case appClosed, permission, identity, format
}

/// An ephemeral connection to the App's existing service. Never encoded or logged.
public struct AntigravityConnection {
    public let ports: [Int]
    let csrfToken: String
    let isCurrent: () -> Bool

    public init(ports: [Int], csrfToken: String, isCurrent: @escaping () -> Bool) {
        self.ports = ports; self.csrfToken = csrfToken; self.isCurrent = isCurrent
    }
}

public enum AntigravityLocalService {
    private static let binary = "/Applications/Antigravity.app/Contents/Resources/bin/language_server"
    private static let hostBinary = "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
    private static let scopeURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/antigravity/credential-user-scope")

    /// Newer services use plain HTTP on the same verified loopback listener.
    /// Retry only a failed TLS handshake, with the same identity, port and read-only RPC.
    static func data(for request: URLRequest, session: URLSession, connection: AntigravityConnection)
        async throws -> (data: Data, response: URLResponse, url: URL) {
        guard connection.isCurrent() else { throw AntigravityReadError.identity }
        let methods = ["GetUserStatus", "RetrieveUserQuotaSummary", "GetAllCascadeTrajectories"]
        guard let url = request.url, ["https", "http"].contains(url.scheme), url.host == "127.0.0.1",
              let port = url.port, connection.ports.contains(port), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, request.httpMethod == "POST",
              methods.contains(url.lastPathComponent),
              url.path == "/exa.language_server_pb.LanguageServerService/\(url.lastPathComponent)",
              request.value(forHTTPHeaderField: "x-codeium-csrf-token") == connection.csrfToken,
              request.value(forHTTPHeaderField: "Authorization") == nil else { throw AntigravityReadError.format }
        var currentRequest = request
        let result: (Data, URLResponse)
        do { result = try await session.data(for: currentRequest) }
        catch {
            guard connection.isCurrent() else { throw AntigravityReadError.identity }
            let failure = error as NSError
            guard url.scheme == "https", failure.domain == NSURLErrorDomain,
                  failure.code == NSURLErrorSecureConnectionFailed,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw error }
            components.scheme = "http"
            guard let localURL = components.url else { throw AntigravityReadError.format }
            currentRequest.url = localURL
            result = try await session.data(for: currentRequest)
        }
        guard connection.isCurrent() else { throw AntigravityReadError.identity }
        return (result.0, result.1, currentRequest.url!)
    }

    public static func discover() throws -> AntigravityConnection {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { throw AntigravityReadError.permission }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let bytes = Int32(pids.count * MemoryLayout<Int32>.size)
        let found = proc_listallpids(&pids, bytes)
        guard found > 0 else { throw AntigravityReadError.permission }
        let matches = pids.prefix(Int(found)).filter { path($0) == binary }
        guard !matches.isEmpty else { throw AntigravityReadError.appClosed }
        // Multiple desktop services are ambiguous: never choose an arbitrary account.
        guard matches.count == 1, let pid = matches.first, let info = identity(pid),
              info.pbi_uid == getuid(), path(Int32(info.pbi_ppid)) == hostBinary,
              let parent = identity(Int32(info.pbi_ppid)), parent.pbi_uid == getuid() else {
            throw AntigravityReadError.identity
        }
        let scope = try? Data(contentsOf: scopeURL)
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, (4...1_048_576).contains(size) else {
            throw AntigravityReadError.permission
        }
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
        guard result == 0 else { throw AntigravityReadError.permission }
        data.count = size
        let token = csrfToken(fromProcessArguments: data)
        data.resetBytes(in: 0..<data.count)
        guard let token else { throw AntigravityReadError.format }
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-Fpn"]
        task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
        try task.run()
        let deadline = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: deadline)
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit(); deadline.cancel()
        guard task.terminationStatus == 0 else { throw AntigravityReadError.identity }
        let ports = listenerPorts(String(decoding: output, as: UTF8.self), pid: pid)
        guard !ports.isEmpty else { throw AntigravityReadError.format }
        let current = {
            guard path(pid) == binary, let new = identity(pid), new.pbi_uid == info.pbi_uid,
                  new.pbi_start_tvsec == info.pbi_start_tvsec, new.pbi_start_tvusec == info.pbi_start_tvusec,
                  new.pbi_ppid == info.pbi_ppid, path(Int32(new.pbi_ppid)) == hostBinary,
                  let newParent = identity(Int32(new.pbi_ppid)), newParent.pbi_start_tvsec == parent.pbi_start_tvsec,
                  newParent.pbi_start_tvusec == parent.pbi_start_tvusec else { return false }
            return (try? Data(contentsOf: scopeURL)) == scope
        }
        guard current() else { throw AntigravityReadError.identity }
        return AntigravityConnection(ports: ports, csrfToken: token, isCurrent: current)
    }

    /// KERN_PROCARGS2 = argc, executable, padding, argc NUL-terminated arguments, environment.
    public static func csrfToken(fromProcessArguments data: Data) -> String? {
        guard data.count > 4 else { return nil }
        let bytes = Array(data)
        let argc = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        guard (1...4096).contains(argc) else { return nil }
        var cursor = 4
        func next() -> String? {
            guard cursor < bytes.count, let end = bytes[cursor...].firstIndex(of: 0),
                  let text = String(bytes: bytes[cursor..<end], encoding: .utf8) else { return nil }
            cursor = end + 1; return text
        }
        guard next() != nil else { return nil }
        while cursor < bytes.count && bytes[cursor] == 0 { cursor += 1 }
        for _ in 0..<argc { guard next() != nil else { return nil } }
        var tokens: [String] = []
        while cursor < bytes.count {
            guard let entry = next() else { return nil }
            let prefix = "ANTIGRAVITY_SERVER_CSRF_TOKEN="
            if entry.hasPrefix(prefix) { tokens.append(String(entry.dropFirst(prefix.count))) }
        }
        guard tokens.count == 1, let token = tokens.first, UUID(uuidString: token) != nil else { return nil }
        return token
    }

    public static func listenerPorts(_ output: String, pid: Int32) -> [Int] {
        var owner: Int32?, ports = Set<Int>()
        for line in output.split(separator: "\n") {
            if line.first == "p" { owner = Int32(line.dropFirst()); continue }
            guard owner == pid, line.first == "n" else { continue }
            let address = line.dropFirst()
            guard let colon = address.lastIndex(of: ":"), let port = Int(address[address.index(after: colon)...]),
                  (1...65535).contains(port), ["127.0.0.1", "[::1]"].contains(String(address[..<colon])) else { continue }
            ports.insert(port)
        }
        return ports.sorted()
    }

    private static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
    private static func identity(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }
}
