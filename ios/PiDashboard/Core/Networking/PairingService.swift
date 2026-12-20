import Foundation
import UIKit

/// Device side of upstream's server-keypair pairing (`add-server-keypair-pairing`):
///
/// 1. Challenge each https URL from the payload; accept the first whose
///    signed nonce verifies and whose fingerprint equals the payload `id`.
/// 2. `POST /api/pair/redeem {code, deviceKey?}` → `{pendingId, confirmCode}`.
/// 3. Show the 8-digit confirm code; the operator types it into the desktop
///    dashboard (Settings ▸ Gateway, or the approval dialog that pops up).
/// 4. Poll `POST /api/pair/poll {pendingId}` until `approved` → bearer token.
@MainActor
@Observable
final class PairingService {
    enum Phase: Equatable {
        case idle
        case verifying
        case waitingForApproval(confirmCode: String)
        case done(ServerProfile)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private var task: Task<Void, Never>?

    func start(payloadText: String, label: String?) {
        cancel()
        task = Task { await run(payloadText: payloadText, label: label) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func run(payloadText: String, label: String?) async {
        do {
            let payload = try PairingPayload.decode(payloadText)
            phase = .verifying
            let (client, proof) = try await firstVerified(payload)

            let deviceKey = DeviceKey()
            var body: [String: JSONValue] = ["code": .string(payload.code)]
            if let nonce = proof.deviceNonce {
                body["deviceKey"] = .object(try deviceKey.redeemProof(fingerprint: payload.id, deviceNonce: nonce))
            }
            let redeemed = try await client.post("/api/pair/redeem", body: .object(body))
            guard let pendingId = redeemed["pendingId"]?.string,
                  let confirm = redeemed["confirmCode"]?.string else { throw APIError.badResponse(200) }
            phase = .waitingForApproval(confirmCode: confirm)

            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                let poll = try await client.post("/api/pair/poll", body: ["pendingId": .string(pendingId)])
                switch poll["status"]?.string {
                case "pending":
                    continue
                case "approved":
                    guard let token = poll["token"]?.string else { throw APIError.badResponse(200) }
                    let name = (label?.isEmpty == false ? label : client.baseURL.host()) ?? "pi-dashboard"
                    let profile = ServerProfile(id: payload.id, label: name, urls: payload.urls,
                                                pinnedPublicKey: proof.publicKey, pairedAt: .now,
                                                lastURL: client.baseURL.absoluteString)
                    try ServerVault.setBearer(token, for: profile.id)
                    if proof.deviceNonce != nil { try ServerVault.setDeviceKey(deviceKey, for: profile.id) }
                    var all = ServerVault.load().filter { $0.id != profile.id }
                    all.append(profile)
                    ServerVault.save(all)
                    phase = .done(profile)
                    return
                case "rejected":
                    throw PairingError("The dashboard declined this device.")
                default:
                    throw PairingError("Pairing expired. Create a new pairing code on the dashboard and try again.")
                }
            }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func firstVerified(_ payload: PairingPayload) async throws -> (APIClient, ChallengeResponse) {
        let urls = payload.httpsURLs
        guard !urls.isEmpty else { throw PairingError("The pairing code has no https address for this server.") }
        var lastError: Error = PairingError("No address answered.")
        for url in urls {
            let client = APIClient(baseURL: url)
            do {
                let proof = try await client.challenge()
                guard proof.fingerprint == payload.id else {
                    lastError = APIError.identityMismatch("\(url.host() ?? url.absoluteString) is a different server")
                    continue
                }
                return (client, proof)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static var defaultDeviceName: String { UIDevice.current.name }
}

struct PairingError: Error, LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}
