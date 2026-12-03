import Foundation
import Security

/// The iCloud copy of the servers and topics, one key per record.
final class CloudStore {
    /// Local builds are ad-hoc signed and can't carry the iCloud entitlement.
    static let isAvailable: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
    }()

    private static let storeIDKey = "store"
    private static let serverPrefix = "server."
    private static let topicPrefix = "topic."

    private let store = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?

    func start(onChange: @escaping @MainActor () -> Void) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
        store.synchronize()
    }

    /// - Parameter base: Stands in for records this version can't read, so they're left alone.
    func load(base: SharedConfig) -> SharedConfig {
        Self.decode(store.dictionaryRepresentation, base: base)
    }

    func save(_ config: SharedConfig, replacing old: SharedConfig) {
        for (key, data) in Self.changes(from: old, to: config) {
            if let data { store.set(data, forKey: key) } else { store.removeObject(forKey: key) }
        }
        if config.storeID != old.storeID { store.set(config.storeID, forKey: Self.storeIDKey) }
    }

    static func decode(_ values: [String: Any], base: SharedConfig) -> SharedConfig {
        var config = SharedConfig()
        config.storeID = values[storeIDKey] as? String
        config.servers = records(in: values, prefix: serverPrefix, base: base.servers)
        config.topics = records(in: values, prefix: topicPrefix, base: base.topics)
        return config
    }

    static func changes(from old: SharedConfig, to new: SharedConfig) -> [String: Data?] {
        changes(from: old.servers, to: new.servers, prefix: serverPrefix)
            .merging(changes(from: old.topics, to: new.topics, prefix: topicPrefix)) { $1 }
    }

    private static func records<Record: Decodable>(in values: [String: Any], prefix: String, base: [UUID: Record]) -> [UUID: Record] {
        var records: [UUID: Record] = [:]
        for (key, value) in values where key.hasPrefix(prefix) {
            guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))) else { continue }
            records[id] = (value as? Data).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } ?? base[id]
        }
        return records
    }

    private static func changes<Record: Encodable & Equatable>(
        from old: [UUID: Record], to new: [UUID: Record], prefix: String
    ) -> [String: Data?] {
        var changes: [String: Data?] = [:]
        for id in Set(old.keys).union(new.keys) where old[id] != new[id] {
            if let record = new[id] {
                guard let data = try? JSONEncoder().encode(record) else { continue }
                changes.updateValue(data, forKey: prefix + id.uuidString)
            } else {
                changes.updateValue(nil, forKey: prefix + id.uuidString)
            }
        }
        return changes
    }
}
