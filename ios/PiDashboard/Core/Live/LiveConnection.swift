import Foundation

/// One authenticated WebSocket to the dashboard's browser gateway (`/ws`).
///
/// Connect sequence (same as upstream's neutral shell `connect.ts`):
/// 1. Challenge the server and require the PINNED fingerprint + public key.
/// 2. Mint a single-use ticket with the bearer (`POST /api/ws-ticket`).
/// 3. Open `wss://host/ws?ticket=…`.
/// Frames are JSON text; a `batch` frame wraps several messages.
final class LiveConnection: NSObject, @unchecked Sendable, URLSessionWebSocketDelegate {
    enum State: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    var onFrame: (@Sendable (JSONValue) -> Void)?
    var onState: (@Sendable (State) -> Void)?

    private let profile: ServerProfile
    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private var pingTimer: Task<Void, Never>?
    private var generation = 0
    private let lock = NSLock()
    private(set) var activeClient: APIClient?

    init(profile: ServerProfile) {
        self.profile = profile
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    /// Resolve a verified base URL and open the socket. Throws on auth / identity failure.
    func connect() async throws {
        let gen = bump()
        onState?(.connecting)
        guard let bearer = ServerVault.bearer(for: profile.id) else { throw APIError.unauthorized }
        let client = try await verifiedClient(bearer: bearer)
        activeClient = client
        let ticket = try await client.wsTicket()
        guard gen == currentGeneration() else { return }
        let ws = session.webSocketTask(with: client.webSocketURL(ticket: ticket))
        ws.maximumMessageSize = 64 * 1024 * 1024
        lock.withLock { task = ws }
        ws.resume()
        receive(on: ws, gen: gen)
        startPing(ws: ws, gen: gen)
    }

    func disconnect() {
        _ = bump()
        pingTimer?.cancel()
        lock.withLock {
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
        }
        onState?(.disconnected)
    }

    func send(_ message: JSONValue) {
        guard let data = try? JSONEncoder().encode(message), let text = String(data: data, encoding: .utf8) else { return }
        let ws = lock.withLock { task }
        ws?.send(.string(text)) { _ in }
    }

    // MARK: - Internals

    private func verifiedClient(bearer: String) async throws -> APIClient {
        var lastError: Error = APIError.identityMismatch("no reachable address")
        for url in profile.preferredURLs {
            let client = APIClient(baseURL: url, bearer: bearer)
            do {
                let proof = try await client.challenge()
                guard proof.fingerprint == profile.id, proof.publicKey == profile.pinnedPublicKey else {
                    throw APIError.identityMismatch("\(url.host() ?? "") presented a different identity")
                }
                return client
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func receive(on ws: URLSessionWebSocketTask, gen: Int) {
        ws.receive { [weak self] result in
            guard let self, gen == self.currentGeneration() else { return }
            switch result {
            case .success(let msg):
                var data: Data?
                switch msg {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: break
                }
                if let data, let frame = try? JSONValue.parse(data) {
                    if frame["type"]?.string == "batch", let inner = frame["messages"]?.array ?? frame["frames"]?.array {
                        inner.forEach { self.onFrame?($0) }
                    } else {
                        self.onFrame?(frame)
                    }
                }
                self.receive(on: ws, gen: gen)
            case .failure(let err):
                self.onState?(.failed(err.localizedDescription))
            }
        }
    }

    private func startPing(ws: URLSessionWebSocketTask, gen: Int) {
        pingTimer?.cancel()
        pingTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard let self, gen == self.currentGeneration() else { return }
                ws.sendPing { err in
                    if let err { self.onState?(.failed(err.localizedDescription)) }
                }
            }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === lock.withLock({ task }) else { return }
        onState?(.connected)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard webSocketTask === lock.withLock({ task }) else { return }
        onState?(.failed("closed (\(closeCode.rawValue))"))
    }

    private func bump() -> Int { lock.withLock { generation += 1; return generation } }
    private func currentGeneration() -> Int { lock.withLock { generation } }
}
