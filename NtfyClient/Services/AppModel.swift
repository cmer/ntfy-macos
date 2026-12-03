import AppKit
import Foundation
import Observation
import UserNotifications

/// App state: configuration, message history, and the glue between
/// connections, notifications and the UI.
@Observable
final class AppModel {
    static let shared = AppModel()

    var config: Config {
        didSet { if config != oldValue { configDidChange(from: oldValue) } }
    }

    /// Newest first.
    private(set) var messages: [StoredMessage]
    /// Short-lived feedback shown in the popover footer (action results, errors).
    private(set) var flash: String?

    let connections = ConnectionManager()
    let notifier = Notifier()

    @ObservationIgnored private let cloud = CloudStore()
    @ObservationIgnored private let persistence: Persistence
    @ObservationIgnored private var knownKeys: Set<String>
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var saveMessagesTask: Task<Void, Never>?
    @ObservationIgnored private var snoozeTask: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?

    init(persistence: Persistence = Persistence()) {
        self.persistence = persistence
        config = persistence.loadConfig() ?? .initial
        let messages = persistence.loadMessages()
        self.messages = messages
        knownKeys = Set(messages.map(\.key))
    }

    func start() {
        connections.onMessage = { [weak self] serverID, message in self?.receive(message, from: serverID) }
        connections.sinceProvider = { [weak self] serverID in self?.resumeTime(for: serverID) }
        notifier.onResponse = { [weak self] key, action in self?.handleNotificationResponse(key: key, action: action) }
        notifier.activate()
        connections.startMonitoring()
        scheduleSnoozeExpiry()
        syncWithCloud()
        syncConnections()
    }

    // MARK: Lookups

    func server(id: Server.ID) -> Server? { config.servers.first { $0.id == id } }
    func topic(id: Topic.ID) -> Topic? { config.topics.first { $0.id == id } }
    func topics(on serverID: Server.ID) -> [Topic] { config.topics.filter { $0.serverID == serverID } }

    func authorization(for server: Server) -> String? {
        guard server.auth != .none else { return nil }
        return NtfyAPI.authorizationHeader(auth: server.auth, username: server.username, secret: Keychain.secret(for: server.id))
    }

    func status(of topic: Topic) -> ConnectionManager.Status? {
        guard topic.isActive, NtfyAPI.isValidTopic(topic.name) else { return nil }
        return connections.status[topic.serverID]
    }

    var unreadCount: Int { messages.count { !$0.read } }

    func unreadCount(topicID: Topic.ID) -> Int {
        messages.count { !$0.read && $0.topicID == topicID }
    }

    var isSnoozed: Bool { (config.settings.snoozedUntil ?? .distantPast) > .now }

    enum IconState { case idle, unread, alert, snoozed }

    var iconState: IconState {
        if isSnoozed { return .snoozed }
        if messages.contains(where: { !$0.read && $0.message.isAlert }) { return .alert }
        if messages.contains(where: { !$0.read }) { return .unread }
        return .idle
    }

    // MARK: Receiving

    private func receive(_ message: NtfyMessage, from serverID: Server.ID) {
        let key = StoredMessage.key(serverID: serverID, messageID: message.id)
        guard !knownKeys.contains(key),
              let topic = config.topics.first(where: { $0.serverID == serverID && $0.name == message.topic }),
              message.date >= topic.subscribedAt.addingTimeInterval(-1)
        else { return }

        knownKeys.insert(key)
        let item = StoredMessage(serverID: serverID, topicID: topic.id, message: message, read: false)
        let index = messages.firstIndex { $0.message.time <= message.time } ?? messages.endIndex
        messages.insert(item, at: index)
        trimHistory()
        scheduleSaveMessages()

        if case let .notify(sound) = DeliveryPolicy.decide(message, topic: topic, snoozedUntil: config.settings.snoozedUntil) {
            post(item, topic: topic, sound: sound)
        }
    }

    private func post(_ item: StoredMessage, topic: Topic, sound: String?) {
        let message = item.message
        let server = server(id: item.serverID)
        var imageURL: URL?
        var imageAuthorization: String?
        if let attachment = message.attachment, attachment.isImage, (attachment.size ?? 0) <= 10_000_000,
           let url = URL(string: attachment.url) {
            imageURL = url
            if let server, url.host() == server.url?.host() { imageAuthorization = authorization(for: server) }
        }
        let request = Notifier.Request(
            key: item.key,
            threadID: topic.id.uuidString,
            title: item.displayTitle(topicTitle: topic.title),
            subtitle: message.title?.isEmpty == false ? topic.title : nil,
            body: message.message ?? "",
            priority: message.effectivePriority,
            sound: sound,
            timeSensitive: topic.timeSensitive,
            actions: message.supportedActions,
            imageURL: imageURL,
            imageAuthorization: imageAuthorization
        )
        Task { await notifier.post(request) }
    }

    /// Resume from the newest message we have for this server. `since` is
    /// inclusive; the duplicate is dropped by key.
    private func resumeTime(for serverID: Server.ID) -> Int? {
        messages.first { $0.serverID == serverID }?.message.time
    }

    // MARK: Message actions

    func open(_ item: StoredMessage) {
        markRead(item)
        if let url = item.message.clickURL {
            NSWorkspace.shared.open(url)
        } else if let attachment = item.message.attachment, let url = URL(string: attachment.url) {
            NSWorkspace.shared.open(url)
        }
    }

    func perform(_ action: NtfyMessage.Action, of item: StoredMessage) {
        markRead(item)
        switch action.action {
        case "view":
            if let url = action.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
        case "http":
            Task {
                do {
                    try await NtfyClient().perform(action)
                    showFlash("\(action.label): done")
                } catch {
                    showFlash("\(action.label) failed: \(error.localizedDescription)")
                }
            }
        default:
            break
        }
        if action.clear == true { notifier.removeDelivered([item.key]) }
    }

    func markRead(_ item: StoredMessage) { setRead(true, for: item) }

    func setRead(_ read: Bool, for item: StoredMessage) {
        guard let index = messages.firstIndex(where: { $0.key == item.key }), messages[index].read != read else { return }
        messages[index].read = read
        if read { notifier.removeDelivered([item.key]) }
        scheduleSaveMessages()
    }

    func markAllRead(topicID: Topic.ID? = nil) {
        var keys: [String] = []
        for index in messages.indices where !messages[index].read && (topicID == nil || messages[index].topicID == topicID) {
            messages[index].read = true
            keys.append(messages[index].key)
        }
        guard !keys.isEmpty else { return }
        notifier.removeDelivered(keys)
        scheduleSaveMessages()
    }

    func delete(_ item: StoredMessage) {
        messages.removeAll { $0.key == item.key }
        notifier.removeDelivered([item.key])
        scheduleSaveMessages()
    }

    func clearHistory() {
        messages.removeAll()
        notifier.removeAllDelivered()
        scheduleSaveMessages()
    }

    private func handleNotificationResponse(key: String, action: String) {
        guard let item = messages.first(where: { $0.key == key }) else { return }
        if action == UNNotificationDefaultActionIdentifier {
            open(item)
        } else if action.hasPrefix(Notifier.actionPrefix),
                  let index = Int(action.dropFirst(Notifier.actionPrefix.count)),
                  item.message.supportedActions.indices.contains(index) {
            perform(item.message.supportedActions[index], of: item)
        } else {
            markRead(item)
        }
    }

    func publish(_ text: String, to topicID: Topic.ID) async throws {
        guard let topic = topic(id: topicID), let server = server(id: topic.serverID), let base = server.url else {
            throw NtfyError.invalidURL
        }
        try await NtfyClient().publish(base: base, topic: topic.name, message: text, authorization: authorization(for: server))
    }

    func sendTestNotification() {
        let request = Notifier.Request(
            key: "test-\(UUID().uuidString)", threadID: "test", title: "✅ ntfy Client is working",
            subtitle: nil, body: "This is what your ntfy messages will look like.", priority: 3,
            sound: SoundName.systemDefault, timeSensitive: false, actions: [], imageURL: nil, imageAuthorization: nil
        )
        Task { await notifier.post(request) }
    }

    // MARK: Topics and servers

    func addTopic(_ topic: Topic) {
        config.topics.append(topic)
        syncConnections()
    }

    func updateTopic(_ topic: Topic) {
        guard let index = config.topics.firstIndex(where: { $0.id == topic.id }) else { return }
        var topic = topic
        let old = config.topics[index]
        if old.name != topic.name || old.serverID != topic.serverID { topic.subscribedAt = .now }
        config.topics[index] = topic
    }

    func removeTopic(id: Topic.ID) {
        config.topics.removeAll { $0.id == id }
        messages.removeAll { $0.topicID == id }
        scheduleSaveMessages()
        syncConnections()
    }

    func updateServer(_ server: Server) {
        guard let index = config.servers.firstIndex(where: { $0.id == server.id }) else { return }
        config.servers[index] = server
    }

    @discardableResult
    func addServer(name: String = "", baseURL: String) -> Server {
        let server = Server(name: name, baseURL: baseURL)
        config.servers.append(server)
        return server
    }

    func removeServer(id: Server.ID) {
        for topic in topics(on: id) { removeTopic(id: topic.id) }
        config.servers.removeAll { $0.id == id }
        Keychain.setSecret(nil, for: id)
    }

    func setSecret(_ secret: String, for serverID: Server.ID) {
        Keychain.setSecret(secret, for: serverID)
        syncConnections()
    }

    /// Handles `ntfy://host/topic` links.
    func handle(url: URL) {
        guard let (base, name) = NtfyAPI.parseSubscribeURL(url) else { return }
        let server = config.servers.first { $0.url == base } ?? addServer(baseURL: base.absoluteString)
        if !config.topics.contains(where: { $0.serverID == server.id && $0.name == name }) {
            addTopic(Topic(serverID: server.id, name: name))
            showFlash("Subscribed to \(name)")
        }
    }

    // MARK: Snooze

    func snooze(until date: Date?) {
        config.settings.snoozedUntil = date
        scheduleSnoozeExpiry()
    }

    private func scheduleSnoozeExpiry() {
        snoozeTask?.cancel()
        guard let until = config.settings.snoozedUntil else { return }
        snoozeTask = Task {
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            config.settings.snoozedUntil = nil
        }
    }

    // MARK: Persistence and syncing

    private func configDidChange(from old: Config) {
        persistence.save(config)
        if config.settings.historyLimit != old.settings.historyLimit {
            trimHistory()
            scheduleSaveMessages()
        }
        // Debounced so typing a topic name doesn't reconnect on every keystroke.
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            syncWithCloud()
            syncConnections()
        }
    }

    // MARK: iCloud

    func setCloudSync(_ on: Bool) {
        config.settings.iCloudSync = on
        if on {
            syncWithCloud()
        } else {
            // Without sync there's only one on/off state per topic.
            for index in config.topics.indices {
                config.topics[index].enabled = config.topics[index].isActive
                config.topics[index].enabledHere = nil
            }
            // Turning it back on merges from scratch, so topics removed here in the meantime
            // come back instead of disappearing from the other Macs.
            persistence.save(SharedConfig())
        }
    }

    private func syncWithCloud() {
        guard config.settings.iCloudSync, CloudStore.isAvailable else { return }
        cloud.start { [weak self] in self?.syncWithCloud() }
        let base = persistence.loadSyncBase()
        let current = cloud.load(base: base)
        let result = ConfigSync.merge(config, cloud: current, base: base)
        apply(result)
        cloud.save(result.shared, replacing: current)
        if result.shared != base { persistence.save(result.shared) }
    }

    func apply(_ result: ConfigSync.Result) {
        guard result.config != config else { return }
        for (old, new) in result.serverIDs {
            if let secret = Keychain.secret(for: old), Keychain.secret(for: new) == nil { Keychain.setSecret(secret, for: new) }
        }
        let removedServers = Set(config.servers.map(\.id)).subtracting(result.config.servers.map(\.id))
        for id in removedServers { Keychain.setSecret(nil, for: id) }

        let topicIDs = Set(result.config.topics.map(\.id))
        let removedTopics = Set(config.topics.map(\.id)).subtracting(topicIDs).subtracting(result.topicIDs.keys)
        if !removedTopics.isEmpty || !result.serverIDs.isEmpty || !result.topicIDs.isEmpty {
            messages = messages.compactMap { item in
                guard !removedTopics.contains(item.topicID) else { return nil }
                var item = item
                item.serverID = result.serverIDs[item.serverID] ?? item.serverID
                item.topicID = result.topicIDs[item.topicID] ?? item.topicID
                return item
            }
            knownKeys.formUnion(messages.map(\.key))
            scheduleSaveMessages()
        }
        config = result.config
    }

    func syncConnections() {
        var desired: [Server.ID: ConnectionManager.Subscription] = [:]
        for server in config.servers {
            guard let base = server.url else { continue }
            let names = Set(topics(on: server.id).filter { $0.isActive && NtfyAPI.isValidTopic($0.name) }.map(\.name))
            guard !names.isEmpty else { continue }
            desired[server.id] = .init(base: base, topics: names.sorted(), authorization: authorization(for: server))
        }
        connections.update(desired)
    }

    private func trimHistory() {
        let limit = max(50, config.settings.historyLimit)
        guard messages.count > limit else { return }
        // Keep the keys of trimmed messages so a catch-up can't resurrect them.
        messages.removeLast(messages.count - limit)
    }

    private func scheduleSaveMessages() {
        saveMessagesTask?.cancel()
        saveMessagesTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            persistence.save(messages)
        }
    }

    func saveNow() {
        persistence.save(config)
        persistence.save(messages)
    }

    private func showFlash(_ text: String) {
        flash = text
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            flash = nil
        }
    }
}
