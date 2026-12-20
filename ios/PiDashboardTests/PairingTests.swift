import CryptoKit
import XCTest
@testable import PiDashboard

final class PairingTests: XCTestCase {
    let payloadJSON = #"{"v":1,"id":"sha256:abc","code":"XYZ123","urls":["https://pi.example.com","http://192.168.1.2:8000"]}"#

    func testDecodesAllForms() throws {
        let b64 = Base64URL.encode(Data(payloadJSON.utf8))
        for form in [payloadJSON, b64, "pi:pair:v1." + b64, "https://pi.example.com/pair#pi:pair:v1." + b64] {
            let p = try PairingPayload.decode(form)
            XCTAssertEqual(p.id, "sha256:abc")
            XCTAssertEqual(p.code, "XYZ123")
            XCTAssertEqual(p.httpsURLs.map(\.absoluteString), ["https://pi.example.com"])
        }
    }

    func testRejectsGarbage() {
        XCTAssertThrowsError(try PairingPayload.decode("hello"))
    }

    func testVerifiesServerChallenge() throws {
        let server = Curve25519.Signing.PrivateKey()
        let spki = Data(ServerIdentity.spkiPrefix) + server.publicKey.rawRepresentation
        let nonce = ServerIdentity.randomNonce()
        let sig = try server.signature(for: Data(nonce.utf8))
        let good = ChallengeResponse(fingerprint: ServerIdentity.fingerprint(ofSPKI: spki),
                                     publicKey: Base64URL.encode(spki), signature: Base64URL.encode(sig),
                                     v: 1, deviceNonce: nil)
        XCTAssertTrue(ServerIdentity.verify(challenge: good, nonce: nonce))
        XCTAssertFalse(ServerIdentity.verify(challenge: good, nonce: "other"))
        let wrongFp = ChallengeResponse(fingerprint: "sha256:nope", publicKey: good.publicKey,
                                        signature: good.signature, v: 1, deviceNonce: nil)
        XCTAssertFalse(ServerIdentity.verify(challenge: wrongFp, nonce: nonce))
    }

    func testPromptAnswerEncoding() {
        XCTAssertEqual(PendingPrompt.encode(confirmed: true), "true")
        XCTAssertEqual(PendingPrompt.encode(values: ["a", "b"]), #"["a","b"]"#)
    }
}
