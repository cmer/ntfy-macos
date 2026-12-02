import AppKit
import Observation
import UserNotifications

/// Posts native notifications and routes clicks and action buttons back to the app.
@Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    /// (message key, action identifier)
    @ObservationIgnored var onResponse: ((String, String) -> Void)?

    @ObservationIgnored private var categories: [String: UNNotificationCategory] = [:]
    @ObservationIgnored private var categoryOrder: [String] = []
    private var center: UNUserNotificationCenter { .current() }

    static let actionPrefix = "action."

    func activate() {
        center.delegate = self
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            await refreshAuthorization()
        }
    }

    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    struct Request {
        var key: String
        var threadID: String
        var title: String
        var subtitle: String?
        var body: String
        var priority: Int
        /// A `SoundName` value, or nil for silent.
        var sound: String?
        var timeSensitive: Bool
        var actions: [NtfyMessage.Action]
        var imageURL: URL?
        /// Sent with the image download when it's hosted on the subscribed server.
        var imageAuthorization: String?
    }

    func post(_ request: Request) async {
        let content = UNMutableNotificationContent()
        content.title = request.title
        if let subtitle = request.subtitle { content.subtitle = subtitle }
        content.body = request.body
        content.threadIdentifier = request.threadID
        content.userInfo = ["key": request.key]
        content.interruptionLevel = switch request.priority {
        case ...2: .passive
        case 5 where request.timeSensitive: .timeSensitive
        default: .active
        }

        // System sounds by name aren't reliably found by UNNotificationSound
        // in a sandboxed app, so anything but the default is played directly.
        var soundToPlay: String?
        switch request.sound {
        case nil, SoundName.none?: content.sound = nil
        case SoundName.systemDefault?: content.sound = .default
        case let name?: soundToPlay = name
        }

        if let category = await registerCategory(for: request) {
            content.categoryIdentifier = category
        }
        if let url = request.imageURL, let attachment = await downloadImage(url, authorization: request.imageAuthorization) {
            content.attachments = [attachment]
        }

        do {
            try await center.add(UNNotificationRequest(identifier: request.key, content: content, trigger: nil))
            if let soundToPlay, authorization == .authorized || authorization == .provisional {
                NSSound(named: soundToPlay)?.play()
            }
        } catch {
            NSLog("ntfy Client: failed to post notification: \(error.localizedDescription)")
        }
    }

    func removeDelivered(_ keys: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: keys)
    }

    func removeAllDelivered() {
        center.removeAllDeliveredNotifications()
    }

    /// Notification buttons come from categories, which must be registered
    /// before posting. ntfy actions differ per message, so each message with
    /// actions gets its own category. Only the most recent ones are kept.
    private func registerCategory(for request: Request) async -> String? {
        guard !request.actions.isEmpty else { return nil }
        let identifier = "msg.\(request.key)"
        let actions = request.actions.prefix(3).enumerated().map { index, action in
            UNNotificationAction(identifier: "\(Self.actionPrefix)\(index)", title: action.label, options: [])
        }
        categories[identifier] = UNNotificationCategory(
            identifier: identifier, actions: Array(actions), intentIdentifiers: [], options: []
        )
        categoryOrder.append(identifier)
        while categoryOrder.count > 50 {
            categories[categoryOrder.removeFirst()] = nil
        }
        center.setNotificationCategories(Set(categories.values))
        // Registration is asynchronous; reading the categories back waits for it.
        _ = await center.notificationCategories()
        return identifier
    }

    private func downloadImage(_ url: URL, authorization: String?) async -> UNNotificationAttachment? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        guard let (file, response) = try? await URLSession.shared.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: file, to: destination)
            return try UNNotificationAttachment(identifier: "image", url: destination)
        } catch {
            return nil
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let key = response.notification.request.content.userInfo["key"] as? String else { return }
        let action = response.actionIdentifier
        await MainActor.run { self.onResponse?(key, action) }
    }
}
