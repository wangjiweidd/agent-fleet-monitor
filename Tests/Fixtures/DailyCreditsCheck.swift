import Foundation
import FleetCore
import FleetAdapters

private func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
private func wbStatus(claimed: Bool, active: Bool = true) -> Data {
    json(["code": 0, "data": ["active": active, "today_checked_in": claimed, "today_credit": 120]])
}
/// Isolated fake server. It rejects any unexpected URL and never reaches a real network.
private final class Server: @unchecked Sendable {
    let lock = NSLock()
    var claimed: Bool
    var writes = 0
    var credentials: [String] = []
    var timeout = false
    var refuse = false
    var rejectionHTTP: Int?
    init(claimed: Bool = false) { self.claimed = claimed }
    func reply(_ request: URLRequest) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        // Allow competing button requests to enter the adapter while this request is suspended.
        Thread.sleep(forTimeInterval: 0.025)
        let path = request.url!.path
        credentials.append(request.value(forHTTPHeaderField: "Cookie") ?? "")
        precondition(request.url!.host == "www.workbuddy.cn" && request.httpMethod == "POST")
        if path == "/billing/meter/checkin-activity-status" { return wbStatus(claimed: claimed) }
        precondition(path == "/billing/meter/daily-checkin")
        writes += 1
        if !refuse && rejectionHTTP == nil { claimed = true }
        if timeout { throw URLError(.timedOut) }
        return json(["code": refuse ? 9999 : 0, "data": ["credit": 120]])
    }
}
private final class MockProtocol: URLProtocol, @unchecked Sendable {
    static var server = Server()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.server.reply(request)
            let write = request.url!.path.hasSuffix("/claim") || request.url!.path.hasSuffix("/daily-checkin")
            let response = HTTPURLResponse(url: request.url!, statusCode: write ? (Self.server.rejectionHTTP ?? 200) : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
private func session(_ server: Server) -> URLSession {
    MockProtocol.server = server
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockProtocol.self]
    return URLSession(configuration: config)
}
private final class CredentialCounter: @unchecked Sendable {
    let lock = NSLock(); var count = 0
    func read() -> String {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count == 1 ? "account-a" : "account-b"
    }
}

@main struct Check {
    static func main() async {
        precondition(WorkBuddyAdapter.parseDailyStatus(wbStatus(claimed: false))?.state == .available)
        precondition(WorkBuddyAdapter.parseDailyStatus(wbStatus(claimed: true))?.state == .claimed)
        precondition(WorkBuddyAdapter.parseDailyStatus(wbStatus(claimed: false, active: false))?.state == .unavailable)
        precondition(WorkBuddyAdapter.parseDailyStatus(json(["code": 0, "data": ["active": 1, "today_checked_in": 0]])) == nil)
        precondition(WorkBuddyAdapter.parseDailyClaim(json(["code": 0])) == nil)
        precondition(WorkBuddyAdapter.parseDailyClaim(json(["code": 1001]))?.state == .claimed)
        precondition(WorkBuddyAdapter.parseDailyClaim(json(["code": 1002]))?.state == .unavailable)
        precondition(WorkBuddyAdapter.parseDailyClaim(json(["code": 1003]))?.state == .unavailable)
        let qwen = QwenWorkAdapter(session: session(Server()))
        let qwenStatus = await qwen.dailyCreditStatus()
        let qwenClaim = await qwen.claimDailyCredit()
        precondition(qwenStatus.state == .unavailable && qwenClaim.state == .unavailable)
        print("PASS 千问办公未开放签到时不查询、不提交或沿用 Qoder 活动")

        do {
            for already in [false, true] {
                let server = Server(claimed: already)
                let adapter: any DailyCreditAdapter = WorkBuddyAdapter(session: session(server), cookieReader: { "account-a" })
                let initial = await adapter.dailyCreditStatus()
                precondition(initial.state == (already ? .claimed : .available) && server.writes == 0)
                await withTaskGroup(of: DailyCreditStatus.self) { group in
                    for _ in 0..<5 { group.addTask { await adapter.claimDailyCredit() } }
                    for await result in group { precondition(result.state == .claimed) }
                }
                precondition(server.writes == (already ? 0 : 1))
            }
            let server = Server(); server.timeout = true
            let counter = CredentialCounter()
            let adapter: any DailyCreditAdapter = WorkBuddyAdapter(session: session(server), cookieReader: { counter.read() })
            let result = await adapter.claimDailyCredit()
            precondition(result.state == .claimed && server.writes == 1 && counter.count == 1)
            precondition(Set(server.credentials).count == 1)
            let refused = Server(); refused.refuse = true
            let rejected: any DailyCreditAdapter = WorkBuddyAdapter(session: session(refused), cookieReader: { "account-a" })
            let rejection = await rejected.claimDailyCredit()
            precondition(rejection.state == .error)
            precondition(refused.writes == 1)
            let forbidden = Server(); forbidden.rejectionHTTP = 403
            let noAccess: any DailyCreditAdapter = WorkBuddyAdapter(session: session(forbidden), cookieReader: { "account-a" })
            let forbiddenResult = await noAccess.claimDailyCredit()
            precondition(forbiddenResult.state == .error && forbiddenResult.note?.contains("403") == true)
            precondition(forbidden.writes == 1)
        }
        print("PASS manual-only writes, repeated clicks, account pinning, timeout confirmation, refusal")
    }
}
