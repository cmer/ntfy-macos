import Foundation
import Testing
@testable import NtfyClient

/// A Mac syncing with an iCloud store shared with other Macs.
private struct Mac {
    var config: Config
    var base = SharedConfig()

    @discardableResult
    mutating func sync(_ cloud: inout [String: Any]) -> ConfigSync.Result {
        let current = CloudStore.decode(cloud, base: base)
        let result = ConfigSync.merge(config, cloud: current, base: base)
        for (key, data) in CloudStore.changes(from: current, to: result.shared) { cloud[key] = data }
        cloud["store"] = result.shared.storeID
        config = result.config
        base = result.shared
        return result
    }
}

struct ConfigSyncTests {
    private var cloud: [String: Any] = [:]
    private var a: Mac
    private var b = Mac(config: .initial)

    init() {
        var config = Config.initial
        config.topics = [Topic(serverID: config.servers[0].id, name: "deploys"), Topic(serverID: config.servers[0].id, name: "uptime")]
        a = Mac(config: config)
        a.sync(&cloud)
        b.sync(&cloud)
    }

    @Test func newMacGetsEverythingWithoutDuplicates() {
        #expect(b.config.servers == a.config.servers)
        #expect(Set(b.config.topics.map(\.id)) == Set(a.config.topics.map(\.id)))
        #expect(b.config.topics.allSatisfy { $0.subscribedAt > .now.addingTimeInterval(-60) })
    }

    @Test mutating func syncingAgainChangesNothing() {
        let before = (a.config, b.config, a.base)
        a.sync(&cloud)
        b.sync(&cloud)
        #expect(a.config == before.0)
        #expect(b.config == before.1)
        #expect(a.base == before.2)
    }

    @Test mutating func enabledSyncsButOverrideStaysLocal() throws {
        let id = a.config.topics[0].id
        a.config.topics[0].enabled = false
        a.config.topics[1].enabledHere = false
        a.config.topics[1].mutedUntil = .distantFuture
        a.sync(&cloud)
        b.sync(&cloud)
        #expect(a.config.topics[1].isActive == false)
        #expect(b.config.topics.first { $0.id == id }?.isActive == false)
        let other = try #require(b.config.topics.first { $0.id != id })
        #expect(other.isActive && other.mutedUntil == nil)

        // An override survives changes from other Macs.
        let index = try #require(b.config.topics.firstIndex { $0.id == other.id })
        b.config.topics[index].displayName = "Up"
        b.sync(&cloud)
        a.sync(&cloud)
        #expect(a.config.topics[1].displayName == "Up")
        #expect(a.config.topics[1].enabledHere == false)
    }

    @Test mutating func removalsSync() {
        a.config.topics.remove(at: 0)
        a.sync(&cloud)
        b.sync(&cloud)
        #expect(b.config.topics.map(\.id) == a.config.topics.map(\.id))
    }

    @Test mutating func editsOnBothMacsAreKept() {
        a.config.topics[0].emoji = "🚀"
        let id = a.config.topics[0].id
        b.config.topics.append(Topic(serverID: b.config.servers[0].id, name: "backups"))
        a.sync(&cloud)
        b.sync(&cloud)
        a.sync(&cloud)
        #expect(b.config.topics.first { $0.id == id }?.emoji == "🚀")
        #expect(a.config.topics.map(\.name).contains("backups"))
    }

    @Test mutating func emptiedOrReplacedStoreRemovesNothing() {
        let before = a.config
        cloud = [:]
        a.sync(&cloud)
        #expect(a.config == before)
        #expect(CloudStore.decode(cloud, base: SharedConfig()).topics.count == 2)

        // Another Apple Account's store.
        var other = Config(servers: [Server(name: "Home", baseURL: "https://ntfy.home.arpa")], topics: [], settings: AppSettings())
        other.topics = [Topic(serverID: other.servers[0].id, name: "house")]
        var otherCloud: [String: Any] = [:]
        var c = Mac(config: other)
        c.sync(&otherCloud)
        a.sync(&otherCloud)
        #expect(Set(a.config.topics.map(\.name)) == ["deploys", "uptime", "house"])
    }

    @Test mutating func joiningMatchesExistingTopicsAndKeepsThemOff() throws {
        var config = Config.initial
        config.topics = [Topic(serverID: config.servers[0].id, name: "deploys", enabled: false, subscribedAt: .distantPast)]
        var c = Mac(config: config)
        let result = c.sync(&cloud)
        #expect(result.serverIDs == [config.servers[0].id: a.config.servers[0].id])
        #expect(result.topicIDs == [config.topics[0].id: a.config.topics[0].id])
        #expect(c.config.servers == a.config.servers)
        #expect(c.config.topics.count == 2)
        let topic = try #require(c.config.topics.first)
        #expect(topic.enabled && !topic.isActive)
        #expect(topic.subscribedAt == .distantPast)
        a.sync(&cloud)
        #expect(a.config.topics[0].isActive)
    }

    /// Both Macs turned on sync before either saw the other's data.
    @Test func simultaneousFirstSyncConverges() {
        func fresh() -> Mac {
            var config = Config.initial
            config.topics = [Topic(serverID: config.servers[0].id, name: "deploys")]
            return Mac(config: config)
        }
        var x = fresh(), y = fresh()
        var cloudX: [String: Any] = [:], cloudY: [String: Any] = [:]
        x.sync(&cloudX)
        y.sync(&cloudY)
        var cloud = cloudX.merging(cloudY) { $1 }
        y.sync(&cloud)
        x.sync(&cloud)
        y.sync(&cloud)
        x.sync(&cloud)
        #expect(x.config.servers == y.config.servers)
        #expect(x.config.topics.map(\.id) == y.config.topics.map(\.id))
        #expect(x.config.servers.count == 1 && x.config.topics.count == 1)
    }

    @Test mutating func serverStillInUseIsKept() {
        let server = Server(name: "Home", baseURL: "https://ntfy.home.arpa")
        a.config.servers.append(server)
        a.sync(&cloud)
        b.sync(&cloud)
        a.config.servers.removeAll { $0.id == server.id }
        b.config.topics.append(Topic(serverID: server.id, name: "house"))
        a.sync(&cloud)
        b.sync(&cloud)
        a.sync(&cloud)
        #expect(b.config.servers.contains(server))
        #expect(a.config.servers.contains(server))
    }

    @Test mutating func unreadableRecordsAreLeftAlone() {
        let key = "topic.\(a.config.topics[0].id.uuidString)"
        let newer = Data("{\"future\":true}".utf8)
        cloud[key] = newer
        a.sync(&cloud)
        b.sync(&cloud)
        #expect(a.config.topics.count == 2 && b.config.topics.count == 2)
        #expect(cloud[key] as? Data == newer)
    }

    @Test func historyFollowsMatchedTopics() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = Persistence(directory: directory)
        var config = Config.initial
        config.topics = [Topic(serverID: config.servers[0].id, name: "deploys")]
        persistence.save(config)
        let message = NtfyMessage(id: "x", time: 5, event: "message", topic: "deploys", message: "hi")
        persistence.save([StoredMessage(serverID: config.servers[0].id, topicID: config.topics[0].id, message: message, read: true)])

        let model = AppModel(persistence: persistence)
        model.apply(ConfigSync.merge(model.config, cloud: CloudStore.decode(cloud, base: SharedConfig()), base: SharedConfig()))
        #expect(model.messages.first?.serverID == a.config.servers[0].id)
        #expect(model.messages.first?.topicID == a.config.topics[0].id)
    }
}
