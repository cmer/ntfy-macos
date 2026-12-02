import Foundation

/// One line of ntfy's JSON stream (`GET /<topics>/json`).
/// See https://docs.ntfy.sh/subscribe/api/#json-message-format
struct NtfyMessage: Codable, Hashable, Identifiable {
    var id: String
    var time: Int
    var event: String
    var topic: String
    var message: String?
    var title: String?
    var tags: [String]?
    var priority: Int?
    var click: String?
    var icon: String?
    var actions: [Action]?
    var attachment: Attachment?
    var contentType: String?

    private enum CodingKeys: String, CodingKey {
        case id, time, event, topic, message, title, tags, priority, click, icon, actions, attachment
        case contentType = "content_type"
    }

    struct Action: Codable, Hashable {
        var id: String?
        /// `view`, `http` or `broadcast` (Android only, ignored here).
        var action: String
        var label: String
        var url: String?
        var method: String?
        var headers: [String: String]?
        var body: String?
        var clear: Bool?

        var isSupported: Bool { action == "view" || action == "http" }
    }

    struct Attachment: Codable, Hashable {
        var name: String
        var type: String?
        var size: Int?
        var expires: Int?
        var url: String

        var isImage: Bool {
            if let type { return type.hasPrefix("image/") }
            let ext = (name as NSString).pathExtension.lowercased()
            return ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(ext)
        }
    }

    var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
    var effectivePriority: Int { priority ?? 3 }
    var emojis: [String] { (tags ?? []).compactMap { Emoji.shortcodes[$0] } }
    var plainTags: [String] { (tags ?? []).filter { Emoji.shortcodes[$0] == nil } }
    var isMarkdown: Bool { contentType == "text/markdown" }
    var clickURL: URL? { click.flatMap(URL.init(string:)) }
    var supportedActions: [Action] { (actions ?? []).filter(\.isSupported) }

    /// High priority or a failure tag. Gets the topic's alert sound and red styling.
    var isAlert: Bool {
        effectivePriority >= 4 || !(Set(tags ?? []).isDisjoint(with: Emoji.alertTags))
    }

    static let decoder = JSONDecoder()
}

/// A received message plus local state, as kept in history.
struct StoredMessage: Codable, Hashable, Identifiable {
    var serverID: UUID
    var topicID: UUID
    var message: NtfyMessage
    var read: Bool

    /// Message ids are only unique per server.
    static func key(serverID: UUID, messageID: String) -> String {
        "\(serverID.uuidString.prefix(8))-\(messageID)"
    }

    var key: String { Self.key(serverID: serverID, messageID: message.id) }
    var id: String { key }
    var date: Date { message.date }

    /// Emoji from the tags, then the message title, falling back to the topic name.
    func displayTitle(topicTitle: String) -> String {
        let title = message.title?.isEmpty == false ? message.title! : topicTitle
        let emojis = message.emojis.joined()
        return emojis.isEmpty ? title : "\(emojis) \(title)"
    }
}
