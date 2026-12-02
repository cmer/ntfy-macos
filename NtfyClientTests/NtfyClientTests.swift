import Foundation
import Testing
@testable import NtfyClient

struct MessageDecodingTests {
    @Test func decodesFullMessage() throws {
        let json = """
        {"id":"sPs71M8A2T","time":1764600000,"expires":1764643200,"event":"message","topic":"deploys",
         "title":"Deploy failed","message":"Build exited 1","priority":5,"tags":["x","production"],
         "click":"https://example.com/logs","content_type":"text/markdown",
         "actions":[{"id":"a1","action":"view","label":"View logs","url":"https://example.com/logs","clear":true},
                    {"id":"a2","action":"http","label":"Retry","url":"https://example.com/retry","method":"PUT","headers":{"X-Key":"1"},"body":"go"},
                    {"id":"a3","action":"broadcast","label":"Android only"}],
         "attachment":{"name":"door.jpg","type":"image/jpeg","size":1234,"expires":1764643200,"url":"https://ntfy.sh/file/abc.jpg"}}
        """
        let message = try NtfyMessage.decoder.decode(NtfyMessage.self, from: Data(json.utf8))
        #expect(message.title == "Deploy failed")
        #expect(message.isMarkdown)
        #expect(message.emojis == ["❌"])
        #expect(message.plainTags == ["production"])
        #expect(message.isAlert)
        #expect(message.supportedActions.map(\.label) == ["View logs", "Retry"])
        #expect(message.supportedActions[1].headers == ["X-Key": "1"])
        #expect(message.attachment?.isImage == true)
        #expect(message.clickURL?.host() == "example.com")
    }

    @Test func decodesKeepaliveAndMinimalMessage() throws {
        let keepalive = try NtfyMessage.decoder.decode(
            NtfyMessage.self, from: Data(#"{"id":"k","time":1,"event":"keepalive","topic":"a,b"}"#.utf8)
        )
        #expect(keepalive.event == "keepalive")

        let minimal = try NtfyMessage.decoder.decode(
            NtfyMessage.self, from: Data(#"{"id":"m","time":1,"event":"message","topic":"a","message":"hi"}"#.utf8)
        )
        #expect(minimal.effectivePriority == 3)
        #expect(!minimal.isAlert)
    }

    @Test func displayTitleUsesEmojiAndFallsBackToTopic() {
        let server = UUID()
        var message = NtfyMessage(id: "1", time: 0, event: "message", topic: "deploys", tags: ["white_check_mark", "api"])
        let item = StoredMessage(serverID: server, topicID: UUID(), message: message, read: false)
        #expect(item.displayTitle(topicTitle: "Deploys") == "✅ Deploys")

        message.title = "Deployed api"
        let titled = StoredMessage(serverID: server, topicID: UUID(), message: message, read: false)
        #expect(titled.displayTitle(topicTitle: "Deploys") == "✅ Deployed api")
    }
}

struct DeliveryPolicyTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var topic = Topic(serverID: UUID(), name: "t", sound: "Glass", alertSound: "Basso")

    func message(priority: Int? = nil, tags: [String]? = nil) -> NtfyMessage {
        NtfyMessage(id: "1", time: 0, event: "message", topic: "t", tags: tags, priority: priority)
    }

    @Test func normalAndAlertSounds() {
        #expect(DeliveryPolicy.decide(message(), topic: topic, snoozedUntil: nil, now: now) == .notify(sound: "Glass"))
        #expect(DeliveryPolicy.decide(message(tags: ["x"]), topic: topic, snoozedUntil: nil, now: now) == .notify(sound: "Basso"))
        #expect(DeliveryPolicy.decide(message(priority: 4), topic: topic, snoozedUntil: nil, now: now) == .notify(sound: "Basso"))
        #expect(DeliveryPolicy.decide(message(priority: 2), topic: topic, snoozedUntil: nil, now: now) == .notify(sound: nil))
    }

    @Test func historyOnlyCases() {
        #expect(DeliveryPolicy.decide(message(), topic: topic, snoozedUntil: now.addingTimeInterval(60), now: now) == .historyOnly)
        #expect(DeliveryPolicy.decide(message(), topic: topic, snoozedUntil: now.addingTimeInterval(-60), now: now) == .notify(sound: "Glass"))

        var muted = topic
        muted.mutedUntil = now.addingTimeInterval(60)
        #expect(DeliveryPolicy.decide(message(), topic: muted, snoozedUntil: nil, now: now) == .historyOnly)

        var picky = topic
        picky.minPriority = 4
        #expect(DeliveryPolicy.decide(message(priority: 3), topic: picky, snoozedUntil: nil, now: now) == .historyOnly)
        #expect(DeliveryPolicy.decide(message(priority: 5), topic: picky, snoozedUntil: nil, now: now) == .notify(sound: "Basso"))

        var silent = topic
        silent.showNotifications = false
        #expect(DeliveryPolicy.decide(message(priority: 5), topic: silent, snoozedUntil: nil, now: now) == .historyOnly)
    }

    @Test func noneSoundIsSilent() {
        var quiet = topic
        quiet.sound = SoundName.none
        #expect(DeliveryPolicy.decide(message(), topic: quiet, snoozedUntil: nil, now: now) == .notify(sound: nil))
    }
}

struct NtfyAPITests {
    @Test(arguments: [
        ("ntfy.sh", "https://ntfy.sh"),
        ("https://ntfy.sh/", "https://ntfy.sh"),
        ("  http://10.0.0.5:8080  ", "http://10.0.0.5:8080"),
        ("https://example.com/ntfy/", "https://example.com/ntfy"),
    ])
    func normalizesBaseURL(input: String, expected: String) {
        #expect(NtfyAPI.normalizedBaseURL(input)?.absoluteString == expected)
    }

    @Test func rejectsBadBaseURLs() {
        #expect(NtfyAPI.normalizedBaseURL("") == nil)
        #expect(NtfyAPI.normalizedBaseURL("https://") == nil)
        #expect(NtfyAPI.normalizedBaseURL("ftp://ntfy.sh") == nil)
    }

    @Test func buildsStreamURL() {
        let base = URL(string: "https://example.com/ntfy")!
        #expect(NtfyAPI.streamURL(base: base, topics: ["a", "b_2"], since: nil).absoluteString
            == "https://example.com/ntfy/a,b_2/json")
        #expect(NtfyAPI.streamURL(base: base, topics: ["a"], since: 1700000000).absoluteString
            == "https://example.com/ntfy/a/json?since=1700000000")
    }

    @Test func validatesTopicNames() {
        #expect(NtfyAPI.isValidTopic("deploys-2_prod"))
        #expect(!NtfyAPI.isValidTopic(""))
        #expect(!NtfyAPI.isValidTopic("has space"))
        #expect(!NtfyAPI.isValidTopic("a,b"))
        #expect(!NtfyAPI.isValidTopic(String(repeating: "a", count: 65)))
        #expect(NtfyAPI.isValidTopic(NtfyAPI.randomTopicName()))
    }

    @Test func authorizationHeaders() {
        #expect(NtfyAPI.authorizationHeader(auth: .basic, username: "phil", secret: "mypass") == "Basic cGhpbDpteXBhc3M=")
        #expect(NtfyAPI.authorizationHeader(auth: .token, username: "", secret: "tk_abc") == "Bearer tk_abc")
        #expect(NtfyAPI.authorizationHeader(auth: .token, username: "", secret: "") == nil)
        #expect(NtfyAPI.authorizationHeader(auth: .none, username: "", secret: "x") == nil)
    }

    @Test func parsesSubscribeLinks() throws {
        let secure = try #require(NtfyAPI.parseSubscribeURL(URL(string: "ntfy://ntfy.sh/mytopic")!))
        #expect(secure.base.absoluteString == "https://ntfy.sh")
        #expect(secure.topic == "mytopic")

        let insecure = try #require(NtfyAPI.parseSubscribeURL(URL(string: "ntfy://10.0.0.5:8080/alerts?secure=false")!))
        #expect(insecure.base.absoluteString == "http://10.0.0.5:8080")

        #expect(NtfyAPI.parseSubscribeURL(URL(string: "ntfy://ntfy.sh/")!) == nil)
        #expect(NtfyAPI.parseSubscribeURL(URL(string: "https://ntfy.sh/topic")!) == nil)
    }
}

struct ConfigTests {
    @Test func decodesOlderConfigWithMissingFields() throws {
        let serverID = UUID()
        let json = """
        {"servers":[{"id":"\(serverID)","baseURL":"https://ntfy.sh"}],
         "topics":[{"id":"\(UUID())","serverID":"\(serverID)","name":"deploys"}]}
        """
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.servers.first?.auth == Server.Auth.none)
        #expect(config.topics.first?.sound == SoundName.systemDefault)
        #expect(config.topics.first?.subscribedAt == .distantPast)
        #expect(config.settings.historyLimit == 500)
    }

    @Test func persistenceRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = Persistence(directory: directory)

        var config = Config.initial
        config.topics.append(Topic(serverID: config.servers[0].id, name: "deploys", mutedUntil: .distantFuture))
        persistence.save(config)
        #expect(persistence.loadConfig() == config)

        let message = NtfyMessage(id: "x", time: 5, event: "message", topic: "deploys", message: "hi")
        let stored = [StoredMessage(serverID: config.servers[0].id, topicID: config.topics[0].id, message: message, read: true)]
        persistence.save(stored)
        #expect(persistence.loadMessages() == stored)
    }
}

struct RelativeTimeTests {
    @Test func formatsShortTimes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(RelativeTime.short(now.addingTimeInterval(-10), now: now) == "now")
        #expect(RelativeTime.short(now.addingTimeInterval(-125), now: now) == "2m")
        #expect(RelativeTime.short(now.addingTimeInterval(-3 * 3600), now: now) == "3h")
        #expect(RelativeTime.short(now.addingTimeInterval(-2 * 86400), now: now) == "2d")
    }
}
