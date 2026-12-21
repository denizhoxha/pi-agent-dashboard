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

/// A command the composer can autocomplete after "/".
struct SlashCommand: Hashable, Sendable, Identifiable {
    var name: String
    var description: String?
    var source: String
    var id: String { name }

    /// Always available (handled by pi itself).
    static let builtins: [SlashCommand] = [
        SlashCommand(name: "compact", description: "Summarise the conversation to free up context", source: "builtin"),
        SlashCommand(name: "reload", description: "Reload extensions, skills and prompts", source: "builtin"),
        SlashCommand(name: "new", description: "Start a fresh conversation in this session", source: "builtin"),
    ]
}

struct FileSuggestion: Hashable, Sendable, Identifiable {
    var path: String
    var isDirectory: Bool
    var id: String { path }
}

/// An image attached to a prompt (base64, as `ImageContent`).
struct PromptImage: Hashable, Sendable, Identifiable {
    let id = UUID()
    var mimeType: String
    var data: String
    var json: JSONValue { ["type": "image", "data": .string(data), "mimeType": .string(mimeType)] }
}

/// A non-image file sent with a prompt. The protocol only carries images, so files
/// travel as text: code/text as-is, PDFs as their extracted text.
struct PromptFile: Hashable, Sendable, Identifiable {
    let id = UUID()
    var name: String
    var text: String

    /// The message followed by each file as a labelled block the agent can read.
    static func compose(_ message: String, files: [PromptFile]) -> String {
        guard !files.isEmpty else { return message }
        let blocks = files.map { "<file name=\"\($0.name)\">\n\($0.text)\n</file>" }
        let head = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return ((head.isEmpty ? [] : [head]) + blocks).joined(separator: "\n\n")
    }
}

enum ThinkingLevel {
    static let all = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]
}

/// What the composer should suggest for the text being typed.
enum ComposerQuery: Equatable {
    case command(String)            // text after a leading "/"
    case file(String)               // text after the "@" being typed

    static func parse(_ text: String) -> ComposerQuery? {
        if text.hasPrefix("/"), !text.contains(" "), !text.contains("\n") {
            return .command(String(text.dropFirst()))
        }
        guard let last = text.split(separator: " ", omittingEmptySubsequences: false).last,
              last.hasPrefix("@"), !last.contains("\n") else { return nil }
        return .file(String(last.dropFirst()))
    }

    /// `text` with the token being typed replaced by the chosen completion.
    static func complete(_ text: String, with value: String) -> String {
        switch parse(text) {
        case .command: return "/" + value + " "
        case .file:
            var parts = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            parts[parts.count - 1] = "@" + value
            return parts.joined(separator: " ") + (value.hasSuffix("/") ? "" : " ")
        case nil: return text
        }
    }
}

/// A process the agent left running (dev server, watcher, background job).
struct AgentProcess: Hashable, Sendable, Identifiable {
    var pid: Int
    var pgid: Int
    var command: String
    var elapsedMs: Double
    var label: String?
    var kind: String?
    var id: Int { pid }

    init?(json: JSONValue) {
        guard let pid = json["pid"]?.int, let command = json["command"]?.string else { return nil }
        self.pid = pid
        pgid = json["pgid"]?.int ?? pid
        self.command = command
        elapsedMs = json["elapsedMs"]?.double ?? 0
        label = json["label"]?.string
        kind = json["kind"]?.string
    }
}

struct TimedNotice: Hashable, Sendable {
    var notice: Notice
    var at: Date?
}
