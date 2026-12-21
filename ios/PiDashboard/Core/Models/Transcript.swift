import Foundation

/// A renderable chat row.
enum ChatItem: Identifiable, Hashable, Sendable {
    case user(UserMessage)
    case assistant(AssistantMessage)
    case tool(ToolCall)
    case notice(Notice)

    var id: String {
        switch self {
        case .user(let m): m.id
        case .assistant(let m): m.id
        case .tool(let t): "tool-" + t.id
        case .notice(let n): n.id
        }
    }
}

struct UserMessage: Hashable, Sendable {
    var id: String
    var text: String
    var imageCount: Int
    var timestamp: Date?
}

struct AssistantMessage: Hashable, Sendable {
    var id: String
    var text: String
    var thinking: String
    var model: String?
    var streaming: Bool
    var errorMessage: String?
    var timestamp: Date?
}

struct ToolCall: Hashable, Sendable {
    var id: String            // toolCallId
    var name: String
    var args: JSONValue?
    var output: String
    var isError: Bool
    var running: Bool
    var durationMs: Double?
    var startedAt: Date?
    /// Unified diff the server computed for an edit, when it sends one.
    var diff: String? = nil
    /// Images in the tool's result (base64).
    var images: [ToolImage] = []

    /// Short one-line description used in the collapsed row.
    var summary: String {
        guard let args else { return "" }
        for key in ["command", "path", "file_path", "pattern", "query", "url", "question"] {
            if let s = args[key]?.string, !s.isEmpty { return s }
        }
        let text = args.compactText
        return text == "{}" ? "" : text
    }
}

struct ToolImage: Hashable, Sendable {
    var mimeType: String
    /// Base64. Empty while a large image is still being prepared by the server
    /// (it then arrives in an `attachment_fitted` event carrying the same id).
    var data: String
    var attachmentId: String? = nil

    static func list(from content: JSONValue?) -> [ToolImage] {
        content?.array?.compactMap { part in
            guard part["type"]?.string == "image", let mime = part["mimeType"]?.string else { return nil }
            let data = part["data"]?.string ?? ""
            let id = part["attachmentId"]?.string
            guard !data.isEmpty || id != nil else { return nil }
            return ToolImage(mimeType: mime, data: data, attachmentId: id)
        } ?? []
    }
}

struct Notice: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case error, info, warning, success
        /// Centred divider (e.g. context compacted).
        case marker
        /// Older history the server left out; `text` holds the count.
        case gap
        init(level: String?) {
            switch level {
            case "error": self = .error
            case "warning": self = .warning
            case "success": self = .success
            default: self = .info
            }
        }
    }
    var id: String
    var kind: Kind
    var text: String
}

struct SessionStats: Hashable, Sendable {
    var tokensIn: Double = 0
    var tokensOut: Double = 0
    var cost: Double = 0
    var contextTokens: Double?
    var contextWindow: Double?
}

/// An interactive question the agent is waiting on (`prompt_request`).
struct PendingPrompt: Identifiable, Hashable, Sendable {
    var id: String { promptId }
    var sessionId: String
    var promptId: String
    var question: String
    var type: String            // select | confirm | input | editor | multiselect | batch | ...
    var options: [String]
    var defaultValue: String?
    var message: String?
    /// Steps of a `batch` prompt (several questions answered together).
    var questions: [BatchQuestion] = []

    init?(frame: JSONValue) {
        guard let sid = frame["sessionId"]?.string,
              let pid = frame["promptId"]?.string,
              let p = frame["prompt"] else { return nil }
        sessionId = sid
        promptId = pid
        question = p["question"]?.string ?? ""
        type = p["type"]?.string ?? "input"
        options = p["options"]?.array?.compactMap { $0.string ?? $0["label"]?.string } ?? []
        defaultValue = p["defaultValue"]?.string
        message = p["metadata"]?["message"]?.string
        questions = p["metadata"]?["questions"]?.array?.compactMap(BatchQuestion.init(json:)) ?? []
    }

    /// Encodes an answer exactly like upstream `encodePromptAnswer`.
    static func encode(value: String) -> String { value }
    static func encode(confirmed: Bool) -> String { confirmed ? "true" : "false" }
    static func encode(values: [String]) -> String {
        JSONValue.array(values.map { .string($0) }).compactText
    }
    /// Batch: a JSON array index-aligned with `questions` (`{confirmed}`, `{value}` or `{values}`).
    static func encode(batch answers: [BatchAnswer]) -> String {
        JSONValue.array(answers.map(\.json)).compactText
    }
}

struct BatchQuestion: Hashable, Sendable {
    var method: String          // confirm | select | multiselect | input
    var title: String
    var message: String?
    var options: [String]
    var placeholder: String?
    var allowOther: Bool

    init?(json: JSONValue) {
        guard let method = json["method"]?.string, let title = json["title"]?.string else { return nil }
        self.method = method
        self.title = title
        message = json["message"]?.string
        options = json["options"]?.array?.compactMap { $0.string ?? $0["label"]?.string } ?? []
        placeholder = json["placeholder"]?.string
        allowOther = json["allowOther"]?.bool ?? false
    }
}

enum BatchAnswer: Hashable, Sendable {
    case confirmed(Bool)
    case value(String)
    case values([String])

    var json: JSONValue {
        switch self {
        case .confirmed(let b): ["confirmed": .bool(b)]
        case .value(let s): ["value": .string(s)]
        case .values(let v): ["values": .array(v.map { .string($0) })]
        }
    }

    var summary: String {
        switch self {
        case .confirmed(let b): b ? "Yes" : "No"
        case .value(let s): s
        case .values(let v): v.isEmpty ? "None" : v.joined(separator: ", ")
        }
    }
}

/// The agent is waiting to retry after a provider error.
struct RetryState: Hashable, Sendable {
    var attempt: Int
    var maxAttempts: Int
    var nextAttemptAt: Date?
    var reason: String
}

/// A message waiting in pi's queue: steering (delivered mid-turn) or a follow-up (after the turn).
struct QueuedMessage: Hashable, Sendable, Identifiable {
    /// Steering entries carry an id; follow-ups are addressed by position.
    var steerId: String?
    var index: Int
    var text: String
    var imageCount: Int
    var id: String { steerId ?? "f\(index)" }
}

struct SessionQueue: Hashable, Sendable {
    var steering: [QueuedMessage] = []
    var followUp: [QueuedMessage] = []
    var isEmpty: Bool { steering.isEmpty && followUp.isEmpty }
    var count: Int { steering.count + followUp.count }

    init() {}
    init(frame: JSONValue) {
        steering = (frame["steering"]?.array ?? []).enumerated().map { i, e in
            if let s = e.string { return QueuedMessage(steerId: nil, index: i, text: s, imageCount: 0) }
            return QueuedMessage(steerId: e["id"]?.string, index: i, text: e["text"]?.string ?? "",
                                 imageCount: e["imageCount"]?.int ?? 0)
        }
        followUp = (frame["followUp"]?.array ?? []).enumerated().map { i, e in
            QueuedMessage(steerId: nil, index: i, text: e.string ?? e["text"]?.string ?? "",
                          imageCount: e["imageCount"]?.int ?? 0)
        }
    }
}
