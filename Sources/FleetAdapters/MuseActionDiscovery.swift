import Foundation

/// Find the read-only subscription action in the current deployed frontend, not a pinned build.
enum MuseActionDiscovery {
    enum Failure: Error, Equatable {
        case http(Int)
        case invalidResponse
        case notFound
    }

    static func actionID(in source: String) -> String? {
        let pattern = #"createServerReference[^;]{0,80}["']([0-9a-f]{40,64})["'][^;]{0,240}["']fetchSubscriptionAction["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let range = Range(match.range(at: 1), in: source) else { return nil }
        return String(source[range])
    }

    static func assetPaths(in source: String) -> [String] {
        let pattern = #"(?:/_next/)?static/((?:immutable/)?chunks/[a-zA-Z0-9_-]+\.js)(?:\?[^"'<>\s]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: source) else { return nil }
            return "/_next/static/" + source[range]
        }
    }

    static func discover(cookie: String, session: URLSession) async throws -> String {
        var pageRequest = URLRequest(url: URL(string: "https://muse.ai/subscriptions")!)
        pageRequest.setValue(cookie, forHTTPHeaderField: "Cookie")
        pageRequest.timeoutInterval = 15
        let (data, response) = try await session.data(for: pageRequest)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
        guard data.count < 3_000_000, let page = String(data: data, encoding: .utf8) else { throw Failure.invalidResponse }
        if let action = actionID(in: page) { return action }
        var queue = assetPaths(in: page)
        var seen = Set<String>()
        var index = 0
        let deadline = Date().addingTimeInterval(90)
        // Traverse immutable chunk references. Only public static assets on muse.ai are fetched.
        while index < queue.count, seen.count < 600, Date() < deadline, !Task.isCancelled {
            var batch: [String] = []
            while index < queue.count, batch.count < 12, seen.count < 600 {
                let path = queue[index]; index += 1
                if seen.insert(path).inserted { batch.append(path) }
            }
            let sources = await withTaskGroup(of: String?.self, returning: [String].self) { group in
                for path in batch {
                    group.addTask {
                        var request = URLRequest(url: URL(string: "https://muse.ai" + path)!)
                        request.timeoutInterval = 10
                        guard let (data, response) = try? await session.data(for: request),
                              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 3_000_000 else { return nil }
                        return String(data: data, encoding: .utf8)
                    }
                }
                var result: [String] = []
                for await source in group { if let source { result.append(source) } }
                return result
            }
            for source in sources {
                if let action = actionID(in: source) { return action }
                queue.append(contentsOf: assetPaths(in: source).filter { !seen.contains($0) })
            }
        }
        throw Failure.notFound
    }
}
