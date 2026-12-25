import Foundation

/// A fresh transport per refresh follows current system proxy/network settings.
/// Query-token caches remain in the adapter; no cookies or response cache are needed.
enum QuotaNetwork {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    static func failureNote(_ error: Error) -> String {
        let failure = error as NSError
        guard failure.domain == NSURLErrorDomain else { return "网络请求失败，稍后自动重试" }
        switch failure.code {
        case NSURLErrorTimedOut: return "网络请求超时，稍后自动重试"
        case NSURLErrorNotConnectedToInternet: return "网络未连接，恢复后自动重试"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "网络域名解析失败，稍后自动重试"
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost: return "网络连接中断，稍后自动重试"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
            return "网络安全连接失败，稍后自动重试"
        default: return "网络请求失败（错误 \(failure.code)），稍后自动重试"
        }
    }
}
