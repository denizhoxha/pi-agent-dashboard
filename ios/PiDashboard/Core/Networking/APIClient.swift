import Foundation

enum APIError: Error, LocalizedError {
    case server(String, status: Int)
    case badResponse(Int)
    case insecureURL
    case identityMismatch(String)
    case unauthorized

    var errorDescription: String? {
        switch self {
        case .server(let msg, let status): "\(msg) (\(status))"
        case .badResponse(let s): "Unexpected server response (\(s))"
        case .insecureURL: "Only https servers are supported."
        case .identityMismatch(let d): "Server identity check failed: \(d)"
        case .unauthorized: "This device is no longer authorized. Pair it again."
        }
    }
}

/// Thin REST client for the dashboard. Every JSON route answers
/// `{ success, data?, error? }`; this unwraps that envelope.
struct APIClient: Sendable {
    let baseURL: URL
    var bearer: String?
    var session: URLSession = .shared

    func url(_ path: String) -> URL {
        URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)!
    }

    func get(_ path: String) async throws -> JSONValue {
        var req = URLRequest(url: url(path))
        req.timeoutInterval = 15
        return try await send(req)
    }

    func post(_ path: String, body: JSONValue) async throws -> JSONValue {
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await send(req)
    }

    func patch(_ path: String, body: JSONValue) async throws -> JSONValue {
        var req = URLRequest(url: url(path))
        req.httpMethod = "PATCH"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await send(req)
    }

    func put(_ path: String, body: JSONValue) async throws -> JSONValue {
        var req = URLRequest(url: url(path))
        req.httpMethod = "PUT"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await send(req)
    }

    /// POST that returns the whole `{ success, code, data, error }` envelope, failures included
    /// (for routes whose refusals carry data the caller needs).
    func postEnvelope(_ path: String, body: JSONValue, timeout: TimeInterval = 15) async throws -> JSONValue {
        guard baseURL.scheme == "https" else { throw APIError.insecureURL }
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: req)
        if (response as? HTTPURLResponse)?.statusCode == 401 { throw APIError.unauthorized }
        return try JSONValue.parse(data)
    }

    func postDecoding<T: Decodable>(_ path: String, body: JSONValue, as: T.Type) async throws -> T {
        let data = try await post(path, body: body)
        return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(data))
    }

    private func send(_ request: URLRequest) async throws -> JSONValue {
        guard request.url?.scheme == "https" else { throw APIError.insecureURL }
        var req = request
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw APIError.unauthorized }
        guard let json = try? JSONValue.parse(data) else { throw APIError.badResponse(status) }
        if json["success"]?.bool == false || status >= 400 {
            throw APIError.server(json["error"]?.string ?? "Request failed", status: status)
        }
        return json["data"] ?? json
    }

    /// Challenge the server and verify its signature. Returns the proof.
    func challenge() async throws -> ChallengeResponse {
        let nonce = ServerIdentity.randomNonce()
        var unauth = self
        unauth.bearer = nil
        let proof = try await unauth.postDecoding("/api/pair/challenge", body: ["nonce": .string(nonce)],
                                                  as: ChallengeResponse.self)
        guard ServerIdentity.verify(challenge: proof, nonce: nonce) else {
            throw APIError.identityMismatch("signature invalid")
        }
        return proof
    }

    /// Mint a short-lived single-use WebSocket ticket. The durable bearer
    /// never travels on the socket URL.
    func wsTicket() async throws -> String {
        let data = try await post("/api/ws-ticket", body: ["scope": "browser"])
        guard let t = data["ticket"]?.string else { throw APIError.badResponse(200) }
        return t
    }

    func webSocketURL(ticket: String) -> URL {
        var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        c.scheme = "wss"
        c.path = "/ws"
        c.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        return c.url!
    }
}
