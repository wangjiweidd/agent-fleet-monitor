import Foundation
import FleetCore

/// 额度 adapter 协议：永不抛错，失败一律映射为 snapshot 的 status。
public protocol QuotaAdapter {
    var provider: Provider { get }
    /// 数据来源描述，如 "local-file" / "api-undocumented"
    var sourceDescription: String { get }
    func fetchSnapshot() async -> ProviderQuotaSnapshot
}
