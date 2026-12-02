import Foundation

/// Decides what to do with a message that just arrived.
enum DeliveryPolicy {
    enum Decision: Equatable {
        /// Post a notification. `sound` is a `SoundName` value, or nil for silent.
        case notify(sound: String?)
        /// Keep it in history only.
        case historyOnly
    }

    static func decide(_ message: NtfyMessage, topic: Topic, snoozedUntil: Date?, now: Date = .now) -> Decision {
        if !topic.showNotifications { return .historyOnly }
        if let snoozedUntil, snoozedUntil > now { return .historyOnly }
        if topic.isMuted(at: now) { return .historyOnly }

        let priority = message.effectivePriority
        if priority < topic.minPriority { return .historyOnly }
        // ntfy: min and low priority messages arrive without sound.
        if priority <= 2 { return .notify(sound: nil) }

        let sound = message.isAlert ? topic.alertSound : topic.sound
        return .notify(sound: sound == SoundName.none ? nil : sound)
    }
}
