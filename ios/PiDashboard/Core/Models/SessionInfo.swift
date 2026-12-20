import Foundation

/// One pi session as the server describes it (`DashboardSession` upstream).
///
/// Stored as the raw JSON object so `session_updated` partial merges are
/// trivially correct for every field, including ones this app doesn't know.
struct SessionInfo: Identifiable, Hashable, Sendable {
    var raw: [String: JSONValue]

    init?(json: JSONValue) {
        guard let obj = json.object, obj["id"]?.string != nil else { return nil }
        raw = obj
    }

    var id: String { raw["id"]?.string ?? "" }
    var cwd: String { raw["cwd"]?.string ?? "" }
    var status: SessionStatus { SessionStatus(rawValue: raw["status"]?.string ?? "") ?? .ended }
    var name: String? { raw["name"]?.string }
    var firstMessage: String? { raw["firstMessage"]?.string }
    var model: String? { raw["model"]?.string }
    var thinkingLevel: String? { raw["thinkingLevel"]?.string }
    var currentTool: String? { raw["currentTool"]?.string }
    var cost: Double { raw["cost"]?.double ?? 0 }
    var tokensIn: Double { raw["tokensIn"]?.double ?? 0 }
    var tokensOut: Double { raw["tokensOut"]?.double ?? 0 }
    var contextTokens: Double? { raw["contextTokens"]?.double }
    var contextWindow: Double? { raw["contextWindow"]?.double }
    var unread: Bool { raw["unread"]?.bool ?? false }
    var unreadReason: String? { raw["unreadReason"]?.string }
    var hidden: Bool { raw["hidden"]?.bool ?? false }
    var archived: Bool { raw["archived"]?.bool ?? false }
    var compacting: Bool { raw["compacting"]?.bool ?? false }
    var resuming: Bool { raw["resuming"]?.bool ?? false }
    var gitBranch: String? { raw["gitBranch"]?.string }
    var gitPrNumber: Int? { raw["gitPrNumber"]?.int }
    var source: String? { raw["source"]?.string }
    var piVersion: String? { raw["piVersion"]?.string }

    var startedAt: Date? { raw["startedAt"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var endedAt: Date? { raw["endedAt"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var lastActivityAt: Date? { raw["lastActivityAt"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } }

    /// The time shown on the row (mirrors upstream `selectBadgeTimestamp`).
    var badgeDate: Date? {
        if status == .ended { return endedAt ?? lastActivityAt ?? startedAt }
        return lastActivityAt ?? startedAt
    }

    var processCount: Int { raw["processes"]?.array?.count ?? 0 }

    var displayTitle: String {
        if let n = name, !n.isEmpty { return n }
        if let f = firstMessage, !f.isEmpty { return String(f.prefix(80)) }
        return folderName
    }

    var folderName: String { (cwd as NSString).lastPathComponent }

    var contextFraction: Double? {
        guard let t = contextTokens, let w = contextWindow, w > 0 else { return nil }
        return min(1, t / w)
    }

    /// "Needs you" = the agent is blocked on an `ask_user` style prompt.
    var needsInput: Bool { currentTool == "ask_user" || (unread && unreadReason == "input") }
    var isLive: Bool { status != .ended }

    mutating func merge(_ updates: [String: JSONValue]) {
        for (k, v) in updates { raw[k] = v }
    }
}

enum SessionStatus: String, Sendable {
    case active, idle, streaming, ended

    var label: String {
        switch self {
        case .active: "Active"
        case .idle: "Idle"
        case .streaming: "Working"
        case .ended: "Ended"
        }
    }
}
