import FleetCore

public protocol DailyCreditAdapter: QuotaAdapter {
    func dailyCreditStatus() async -> DailyCreditStatus
    /// Called only from a user action. Query status before sending one claim; never auto-retry writes.
    func claimDailyCredit() async -> DailyCreditStatus
}
