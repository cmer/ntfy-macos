import Foundation

/// Everything the user configures. Persisted as JSON in Application Support.
struct Config: Codable, Equatable {
    var servers: [Server]
    var topics: [Topic]
    var settings: AppSettings

    static var initial: Config {
        Config(servers: [Server(name: "ntfy.sh", baseURL: "https://ntfy.sh")], topics: [], settings: AppSettings())
    }

    init(servers: [Server], topics: [Topic], settings: AppSettings) {
        self.servers = servers
        self.topics = topics
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        servers = try c.value(.servers, default: [])
        topics = try c.value(.topics, default: [])
        settings = try c.value(.settings, default: AppSettings())
    }

    private enum CodingKeys: String, CodingKey { case servers, topics, settings }
}

struct AppSettings: Codable, Equatable {
    /// While set and in the future, messages go to history without a notification.
    var snoozedUntil: Date?
    /// Number of messages kept in history.
    var historyLimit = 500
    /// Keeps servers and topics the same on all Macs. These settings themselves don't sync.
    var iCloudSync = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        historyLimit = try c.value(.historyLimit, default: 500)
        iCloudSync = try c.value(.iCloudSync, default: false)
    }

    private enum CodingKeys: String, CodingKey { case snoozedUntil, historyLimit, iCloudSync }
}

struct Server: Codable, Identifiable, Hashable {
    enum Auth: String, Codable, CaseIterable, Identifiable {
        case none, basic, token
        var id: Self { self }
        var label: String {
            switch self {
            case .none: "None"
            case .basic: "Username & password"
            case .token: "Access token"
            }
        }
    }

    var id: UUID
    var name: String
    var baseURL: String
    var auth: Auth
    /// Only used with `.basic`. The password or token lives in the Keychain.
    var username: String

    init(id: UUID = UUID(), name: String, baseURL: String, auth: Auth = .none, username: String = "") {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.auth = auth
        self.username = username
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.value(.name, default: "")
        baseURL = try c.decode(String.self, forKey: .baseURL)
        auth = try c.value(.auth, default: .none)
        username = try c.value(.username, default: "")
    }

    private enum CodingKeys: String, CodingKey { case id, name, baseURL, auth, username }

    var url: URL? { NtfyAPI.normalizedBaseURL(baseURL) }
    var displayHost: String { url?.host() ?? baseURL }
    var displayName: String { name.isEmpty ? displayHost : name }
}

struct Topic: Codable, Identifiable, Hashable {
    var id: UUID
    var serverID: Server.ID
    var name: String
    var displayName: String
    var emoji: String
    /// Whether to subscribe to this topic. Synced; see `isActive` for this Mac.
    var enabled: Bool
    /// Overrides `enabled` on this Mac only.
    var enabledHere: Bool?
    var showNotifications: Bool
    /// Messages below this priority (1–5) are kept in history only.
    var minPriority: Int
    var sound: String
    /// Used for priority 4–5 and failure tags such as `x` and `rotating_light`.
    var alertSound: String
    /// Priority 5 messages are sent as time-sensitive and can break through Focus.
    var timeSensitive: Bool
    var mutedUntil: Date?
    /// Messages published before this moment are ignored, so subscribing to a
    /// topic doesn't replay the server's cache as a burst of notifications.
    var subscribedAt: Date

    init(
        id: UUID = UUID(), serverID: Server.ID, name: String, displayName: String = "", emoji: String = "🔔",
        enabled: Bool = true, enabledHere: Bool? = nil, showNotifications: Bool = true, minPriority: Int = 1,
        sound: String = SoundName.systemDefault, alertSound: String = "Basso", timeSensitive: Bool = true,
        mutedUntil: Date? = nil, subscribedAt: Date = .now
    ) {
        self.id = id
        self.serverID = serverID
        self.name = name
        self.displayName = displayName
        self.emoji = emoji
        self.enabled = enabled
        self.enabledHere = enabledHere
        self.showNotifications = showNotifications
        self.minPriority = minPriority
        self.sound = sound
        self.alertSound = alertSound
        self.timeSensitive = timeSensitive
        self.mutedUntil = mutedUntil
        self.subscribedAt = subscribedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        serverID = try c.decode(UUID.self, forKey: .serverID)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.value(.displayName, default: "")
        emoji = try c.value(.emoji, default: "🔔")
        enabled = try c.value(.enabled, default: true)
        enabledHere = try c.decodeIfPresent(Bool.self, forKey: .enabledHere)
        showNotifications = try c.value(.showNotifications, default: true)
        minPriority = try c.value(.minPriority, default: 1)
        sound = try c.value(.sound, default: SoundName.systemDefault)
        alertSound = try c.value(.alertSound, default: "Basso")
        timeSensitive = try c.value(.timeSensitive, default: true)
        mutedUntil = try c.decodeIfPresent(Date.self, forKey: .mutedUntil)
        subscribedAt = try c.value(.subscribedAt, default: .distantPast)
    }

    private enum CodingKeys: String, CodingKey {
        case id, serverID, name, displayName, emoji, enabled, enabledHere, showNotifications, minPriority
        case sound, alertSound, timeSensitive, mutedUntil, subscribedAt
    }

    var title: String { displayName.isEmpty ? name : displayName }

    /// Whether this Mac keeps a connection open for the topic.
    var isActive: Bool { enabledHere ?? enabled }

    func isMuted(at date: Date = .now) -> Bool {
        guard let mutedUntil else { return false }
        return mutedUntil > date
    }
}

enum SoundName {
    static let systemDefault = "Default"
    static let none = "None"
    static let system = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]
    static let all = [systemDefault, none] + system
}

enum Priority {
    static func label(_ priority: Int) -> String {
        switch priority {
        case 1: "Min"
        case 2: "Low"
        case 4: "High"
        case 5: "Urgent"
        default: "Default"
        }
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }
}
