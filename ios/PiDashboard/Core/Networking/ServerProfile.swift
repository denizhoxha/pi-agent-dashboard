import Foundation

/// A paired dashboard server. Stored (with its secrets) in the Keychain.
struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    /// Pinned fingerprint `sha256:...` — the server's stable identity.
    var id: String
    var label: String
    var urls: [String]
    var pinnedPublicKey: String
    var pairedAt: Date
    var lastURL: String?

    var preferredURLs: [URL] {
        var list = urls
        if let last = lastURL, let i = list.firstIndex(of: last) { list.remove(at: i); list.insert(last, at: 0) }
        return list.compactMap(URL.init(string:)).filter { $0.scheme == "https" }
    }

    /// The built-in demo "server" (never stored in the Keychain).
    static let demo = ServerProfile(id: "demo", label: "Demo", urls: [], pinnedPublicKey: "",
                                    pairedAt: Date(timeIntervalSince1970: 0), lastURL: nil)

    /// What to call this server in the UI: its host (`label` is this device's own name).
    var displayName: String {
        if id == Self.demo.id { return "Demo" }
        return (lastURL ?? urls.first).flatMap { URL(string: $0)?.host } ?? label
    }
}

/// Keychain-backed list of paired servers plus their bearer/device keys.
enum ServerVault {
    private static let listAccount = "servers.v1"

    static func load() -> [ServerProfile] {
        guard let d = Keychain.get(listAccount) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        return (try? dec.decode([ServerProfile].self, from: d)) ?? []
    }

    static func save(_ servers: [ServerProfile]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .millisecondsSince1970
        if let d = try? enc.encode(servers) { try? Keychain.set(d, for: listAccount) }
    }

    static func bearer(for id: String) -> String? {
        Keychain.get("bearer." + id).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func setBearer(_ token: String, for id: String) throws {
        try Keychain.set(Data(token.utf8), for: "bearer." + id)
    }

    static func setDeviceKey(_ key: DeviceKey, for id: String) throws {
        try Keychain.set(key.raw, for: "devkey." + id)
    }

    static func remove(_ id: String) {
        Keychain.delete("bearer." + id)
        Keychain.delete("devkey." + id)
        save(load().filter { $0.id != id })
    }
}
