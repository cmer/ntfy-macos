import Foundation
import Security

/// JSON files in Application Support (inside the sandbox container).
/// Dates use the default encoding so they round-trip exactly.
struct Persistence {
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "NtfyClient", directoryHint: .isDirectory)) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var configURL: URL { directory.appending(path: "config.json") }
    private var syncURL: URL { directory.appending(path: "sync.json") }
    private var messagesURL: URL { directory.appending(path: "messages.json") }

    func loadConfig() -> Config? { load(Config.self, from: configURL) }
    func save(_ config: Config) { write(config, to: configURL) }
    /// The configuration as of the last iCloud sync.
    func loadSyncBase() -> SharedConfig { load(SharedConfig.self, from: syncURL) ?? SharedConfig() }
    func save(_ syncBase: SharedConfig) { write(syncBase, to: syncURL) }
    func loadMessages() -> [StoredMessage] { load([StoredMessage].self, from: messagesURL) ?? [] }
    func save(_ messages: [StoredMessage]) { write(messages, to: messagesURL) }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        do {
            return try decoder.decode(type, from: data)
        } catch {
            NSLog("ntfy Client: couldn't read \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("ntfy Client: couldn't write \(url.lastPathComponent): \(error)")
        }
    }
}

/// Server passwords and access tokens.
enum Keychain {
    private static let service = "org.bloomworks.ntfy.server"

    static func secret(for serverID: UUID) -> String? {
        var query = baseQuery(serverID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func setSecret(_ secret: String?, for serverID: UUID) {
        SecItemDelete(baseQuery(serverID) as CFDictionary)
        guard let secret, !secret.isEmpty else { return }
        var query = baseQuery(serverID)
        query[kSecValueData as String] = Data(secret.utf8)
        query[kSecAttrLabel as String] = "ntfy Client server credential"
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess { NSLog("ntfy Client: Keychain write failed (\(status))") }
    }

    private static func baseQuery(_ serverID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID.uuidString,
        ]
    }
}
