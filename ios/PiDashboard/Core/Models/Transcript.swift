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
    enum Kind: Hashable, Sendable { case error, info }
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
    }

    /// Encodes an answer exactly like upstream `encodePromptAnswer`.
    static func encode(value: String) -> String { value }
    static func encode(confirmed: Bool) -> String { confirmed ? "true" : "false" }
    static func encode(values: [String]) -> String {
        JSONValue.array(values.map { .string($0) }).compactText
    }
}
