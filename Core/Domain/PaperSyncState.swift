import Foundation

struct PaperCheckState: Codable, Sendable {
    var year: Int
    var checkedAt: Date?
    var retryAt: Date?
    var attempts: Int = 0
}

struct PaperUpdateNotice: Codable, Sendable {
    var id = UUID()
    var inserted: Int
    var revised: Int
    var createdAt = Date()
}

struct PaperSyncState: Codable, Sendable {
    var listPresenceCheckedAt: Date?
    var missingFromList: [String: Date]?
    var notice: PaperUpdateNotice?
    var discoveredAt: Date?
    var historyDiscoveredAt: Date?
    var contentRetries: [String: Date]? = nil
    var checks: [String: PaperCheckState] = [:]
}
