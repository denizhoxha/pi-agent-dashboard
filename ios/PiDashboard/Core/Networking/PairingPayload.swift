import Foundation

/// QR / copy-string pairing payload `{v, id, code, urls[]}`.
/// Accepts every form upstream emits (see shell `decodePayloadString`):
///  - `https://<endpoint>/pair#<payload>` deep link (what the QR encodes)
///  - `pi:pair:v1.<base64url>` copy string
///  - bare base64url or raw JSON
struct PairingPayload: Codable, Hashable, Sendable {
    let v: Int?
    let id: String
    let code: String
    let urls: [String]

    static let prefix = "pi:pair:v1."

    enum DecodeError: Error, LocalizedError {
        case malformed
        var errorDescription: String? { "That doesn't look like a pi-dashboard pairing code." }
    }

    static func decode(_ raw: String) throws -> PairingPayload {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") {
            guard let frag = URLComponents(string: s)?.fragment else { throw DecodeError.malformed }
            s = (frag.removingPercentEncoding ?? frag).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)) }
        let json: Data
        if s.hasPrefix("{") {
            json = Data(s.utf8)
        } else {
            guard let d = Base64URL.decode(s) else { throw DecodeError.malformed }
            json = d
        }
        guard let p = try? JSONDecoder().decode(PairingPayload.self, from: json), !p.id.isEmpty, !p.code.isEmpty
        else { throw DecodeError.malformed }
        return p
    }

    /// Only https origins are acceptable for pairing (upstream D14).
    var httpsURLs: [URL] {
        urls.compactMap { URL(string: $0) }.compactMap { u in
            switch u.scheme {
            case "https": return u
            case "wss":
                var c = URLComponents(url: u, resolvingAgainstBaseURL: false)
                c?.scheme = "https"; c?.path = ""
                return c?.url
            default: return nil
            }
        }
    }
}
