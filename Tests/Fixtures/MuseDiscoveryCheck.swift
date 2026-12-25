import Foundation

private final class DiscoveryProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var status = 200
    private static var body = Data()
    private static var failure: URLError?
    private static var requests: [URLRequest] = []

    static func configure(status: Int = 200, body: Data = Data(), failure: URLError? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.status = status; self.body = body; self.failure = failure; requests = []
    }

    static func capturedRequests() -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(request)
        let status = Self.status, body = Self.body, failure = Self.failure
        Self.lock.unlock()
        if let failure { client?.urlProtocol(self, didFailWithError: failure); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main private struct Check {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DiscoveryProtocol.self]
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        for status in [401, 403, 429, 503] {
            DiscoveryProtocol.configure(status: status)
            do {
                _ = try await MuseActionDiscovery.discover(cookie: "isolated-session", session: session)
                preconditionFailure("HTTP failure must not become a discovered action")
            } catch let error as MuseActionDiscovery.Failure {
                precondition(error == .http(status), "Preserve the actual HTTP status")
            }
            precondition(DiscoveryProtocol.capturedRequests().count == 1, "Failed page must not trigger an asset crawl")
            print("PASS discovery preserves HTTP \(status)")
        }

        let action = "0123456789abcdef0123456789abcdef01234567"
        let source = "(0,x.createServerReference)(\"\(action)\",x.callServer,void 0,x.findSourceMapURL,\"fetchSubscriptionAction\")"
        DiscoveryProtocol.configure(body: Data(source.utf8))
        let discovered = try await MuseActionDiscovery.discover(cookie: "isolated-session", session: session)
        precondition(discovered == action)
        precondition(DiscoveryProtocol.capturedRequests().allSatisfy { $0.httpMethod == "GET" && $0.url?.path == "/subscriptions" })
        print("PASS successful read-only action discovery")

        for (body, expected) in [(Data("<html>no action</html>".utf8), MuseActionDiscovery.Failure.notFound), (Data([0xff]), .invalidResponse)] {
            DiscoveryProtocol.configure(body: body)
            do {
                _ = try await MuseActionDiscovery.discover(cookie: "isolated-session", session: session)
                preconditionFailure("Missing or invalid content must not become an action")
            } catch let error as MuseActionDiscovery.Failure { precondition(error == expected) }
        }
        print("PASS missing action and invalid response remain distinct")

        DiscoveryProtocol.configure(failure: URLError(.notConnectedToInternet))
        do {
            _ = try await MuseActionDiscovery.discover(cookie: "isolated-session", session: session)
            preconditionFailure("Network failure must not become an action")
        } catch let error as URLError { precondition(error.code == .notConnectedToInternet) }
        print("PASS network failure is not an action-discovery miss")
    }
}
