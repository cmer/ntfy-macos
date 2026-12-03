import Foundation

/// The part of the configuration that's the same on every Mac.
struct SharedConfig: Codable, Equatable {
    /// Identifies the iCloud copy. A different one means this Mac hasn't synced with it yet
    /// (first sync, another Apple Account, iCloud data deleted), so a record that's missing
    /// from it was never there rather than deleted.
    var storeID: String?
    var servers: [Server.ID: Server] = [:]
    var topics: [Topic.ID: Topic] = [:]

    init() {}

    init(_ config: Config) {
        servers = Dictionary(config.servers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        topics = Dictionary(config.topics.map { ($0.id, $0.shared) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Merges this Mac's configuration with the iCloud copy, record by record.
enum ConfigSync {
    struct Result {
        var config: Config
        /// What iCloud should hold now; also the base of the next merge.
        var shared: SharedConfig
        /// Servers and topics that took over the ID of the same one in iCloud (old → new).
        var serverIDs: [Server.ID: Server.ID] = [:]
        var topicIDs: [Topic.ID: Topic.ID] = [:]
    }

    /// - Parameter base: What this Mac and iCloud agreed on after the last merge.
    static func merge(_ config: Config, cloud: SharedConfig, base: SharedConfig, now: Date = .now) -> Result {
        var result = Result(config: config, shared: cloud)
        var base = base
        if cloud.storeID == nil || cloud.storeID != base.storeID {
            base = join(&result, cloud: cloud)
        }

        let local = SharedConfig(result.config)
        var merged = SharedConfig()
        merged.storeID = cloud.storeID ?? UUID().uuidString
        merged.servers = merge(local.servers, cloud: cloud.servers, base: base.servers)
        merged.topics = merge(local.topics, cloud: cloud.topics, base: base.topics)
        // One Mac removed a server while another added a topic to it.
        for topic in merged.topics.values where merged.servers[topic.serverID] == nil {
            merged.servers[topic.serverID] = local.servers[topic.serverID] ?? base.servers[topic.serverID]
        }

        result.shared = merged
        result.config.apply(merged, now: now)
        return result
    }

    private static func merge<Record: Equatable>(
        _ local: [UUID: Record], cloud: [UUID: Record], base: [UUID: Record]
    ) -> [UUID: Record] {
        var merged = local
        for id in Set(cloud.keys).union(base.keys) where cloud[id] != base[id] {
            // Changed in iCloud. If it also changed here, iCloud wins, except that an edit beats a removal.
            if local[id] == base[id] || cloud[id] != nil { merged[id] = cloud[id] }
        }
        return merged
    }

    /// First sync with this iCloud copy. Servers and topics were added separately on each Mac, so
    /// match them up instead of ending up with duplicates. Returns the base for the merge.
    private static func join(_ result: inout Result, cloud: SharedConfig) -> SharedConfig {
        var base = SharedConfig()
        guard !cloud.servers.isEmpty else { return base }

        // The server every new install starts with.
        result.config.servers.removeAll { server in
            !result.config.topics.contains { $0.serverID == server.id }
                && Config.initial.servers.contains { $0.isSameAccount(as: server) }
        }

        let localServers = Set(result.config.servers.map(\.id))
        var newServers = cloud.servers.values.filter { !localServers.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        for index in result.config.servers.indices {
            let old = result.config.servers[index]
            guard let match = newServers.firstIndex(where: { $0.isSameAccount(as: old) }) else { continue }
            let new = newServers.remove(at: match)
            result.config.servers[index] = new
            result.serverIDs[old.id] = new.id
            base.servers[old.id] = cloud.servers[old.id] // Now gone here, so it's removed from iCloud too.
            for topic in result.config.topics.indices where result.config.topics[topic].serverID == old.id {
                result.config.topics[topic].serverID = new.id
            }
        }

        let localTopics = Set(result.config.topics.map(\.id))
        var newTopics = cloud.topics.values.filter { !localTopics.contains($0.id) }
        for index in result.config.topics.indices {
            let old = result.config.topics[index]
            if let match = newTopics.firstIndex(where: { $0.serverID == old.serverID && $0.name == old.name }) {
                let new = newTopics.remove(at: match)
                result.config.topics[index].id = new.id
                result.topicIDs[old.id] = new.id
                base.topics[old.id] = cloud.topics[old.id]
            }
            // Turning on sync shouldn't subscribe or unsubscribe this Mac.
            let id = result.config.topics[index].id
            if let shared = cloud.topics[id], old.enabledHere == nil, old.enabled != shared.enabled {
                result.config.topics[index].enabledHere = old.enabled
            }
        }
        return base
    }
}

private extension Server {
    func isSameAccount(as other: Server) -> Bool {
        url != nil && url == other.url && auth == other.auth && username == other.username
    }
}

private extension Topic {
    /// Without the state each Mac keeps for itself.
    var shared: Topic {
        var topic = self
        topic.enabledHere = nil
        topic.mutedUntil = nil
        topic.subscribedAt = .distantPast
        return topic
    }
}

private extension Config {
    /// Takes over the shared records, keeping this Mac's order and per-Mac state.
    mutating func apply(_ shared: SharedConfig, now: Date) {
        let knownServers = Set(servers.map(\.id)), knownTopics = Set(topics.map(\.id))
        servers = servers.compactMap { shared.servers[$0.id] }
            + shared.servers.values.filter { !knownServers.contains($0.id) }
            .sorted { ($0.displayName, $0.id.uuidString) < ($1.displayName, $1.id.uuidString) }

        topics = topics.compactMap { old in
            guard var topic = shared.topics[old.id] else { return nil }
            topic.enabledHere = old.enabledHere
            topic.mutedUntil = old.mutedUntil
            // A topic that's new to this Mac shouldn't replay the server's cache.
            topic.subscribedAt = topic.name == old.name && topic.serverID == old.serverID ? old.subscribedAt : now
            return topic
        } + shared.topics.values.filter { !knownTopics.contains($0.id) }
            .sorted { ($0.title, $0.id.uuidString) < ($1.title, $1.id.uuidString) }
            .map { topic in
                var topic = topic
                topic.subscribedAt = now
                return topic
            }
    }
}
