import Foundation

public enum DailyCreditState: String, Codable, Sendable {
    case available, claimed, unavailable, error
}

/// Only server-confirmed display metadata; no account credentials or session identifiers.
public struct DailyCreditStatus: Codable, Sendable {
    public let state: DailyCreditState
    public let credit: Double?
    public let note: String?
    public let checkedAt: Date

    public init(_ state: DailyCreditState, credit: Double? = nil, note: String? = nil, checkedAt: Date = Date()) {
        self.state = state
        self.credit = credit
        self.note = note
        self.checkedAt = checkedAt
    }
}
