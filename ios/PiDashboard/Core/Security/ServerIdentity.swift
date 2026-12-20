import CryptoKit
import Foundation

/// Server identity checks (upstream `identity.ts` / shell `protocol.ts`).
///
/// The server holds a persistent Ed25519 key. Its fingerprint is
/// `sha256:<base64url(SHA-256(SPKI DER))>`. The app pins fingerprint + public
/// key at pairing time and re-verifies a signed random nonce on every connect,
/// so an impostor answering on the same URL is refused.
enum ServerIdentity {
    /// DER prefix of an Ed25519 SubjectPublicKeyInfo (RFC 8410).
    static let spkiPrefix: [UInt8] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00]

    static func fingerprint(ofSPKI spki: Data) -> String {
        "sha256:" + Base64URL.encode(Data(SHA256.hash(data: spki)))
    }

    static func publicKey(fromSPKIBase64URL b64: String) -> Curve25519.Signing.PublicKey? {
        guard let der = Base64URL.decode(b64), der.count == 44, Array(der.prefix(12)) == spkiPrefix else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: der.suffix(32))
    }

    /// Verifies a `/api/pair/challenge` answer for the nonce we sent.
    /// Returns true only if the signature verifies AND the advertised
    /// fingerprint really is the hash of the advertised key.
    static func verify(challenge: ChallengeResponse, nonce: String) -> Bool {
        guard let key = publicKey(fromSPKIBase64URL: challenge.publicKey),
              let sig = Base64URL.decode(challenge.signature),
              let spki = Base64URL.decode(challenge.publicKey) else { return false }
        guard fingerprint(ofSPKI: spki) == challenge.fingerprint else { return false }
        return key.isValidSignature(sig, for: Data(nonce.utf8))
    }

    static func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Base64URL.encode(Data(bytes))
    }
}

struct ChallengeResponse: Decodable, Sendable {
    let fingerprint: String
    let publicKey: String
    let signature: String
    let v: Int?
    let deviceNonce: String?
}

/// Per-server device key (upstream change `device-key-mutual-check`).
/// Sent with the redeem request so the server can bind the bearer to this
/// device. Optional server-side: pairing still works without it.
struct DeviceKey: Sendable {
    let privateKey: Curve25519.Signing.PrivateKey

    init() { privateKey = Curve25519.Signing.PrivateKey() }
    init(raw: Data) throws { privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: raw) }

    var raw: Data { privateKey.rawRepresentation }
    var publicB64: String { Base64URL.encode(privateKey.publicKey.rawRepresentation) }

    /// Proof body for `POST /api/pair/redeem { deviceKey }`.
    func redeemProof(fingerprint: String, deviceNonce: String) throws -> [String: JSONValue] {
        let msg = "pi-devbind/v1\n\(fingerprint)\n\(deviceNonce)"
        let sig = try privateKey.signature(for: Data(msg.utf8))
        return ["deviceNonce": .string(deviceNonce), "pub": .string(publicB64), "sig": .string(Base64URL.encode(sig))]
    }
}
