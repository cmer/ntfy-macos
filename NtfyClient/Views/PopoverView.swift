import AppKit
import SwiftUI

struct PopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var filter: Topic.ID?
    @State private var feedHeight: CGFloat = 0

    private static let maxFeedHeight: CGFloat = 440

    var body: some View {
        VStack(spacing: 0) {
            header
            if !model.config.topics.isEmpty { chips }
            Divider()
            content
            Divider()
            if !model.config.topics.isEmpty {
                ComposeBar()
                Divider()
            }
            footer
        }
        .frame(width: 380)
        .onChange(of: model.config.topics) {
            if let filter, model.topic(id: filter) == nil { self.filter = nil }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications").font(.system(size: 13.5, weight: .semibold))
                ConnectionSummary()
            }
            Spacer()
            snoozeMenu
            Button(action: showSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(IconButtonStyle())
            .help("Settings")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var snoozeMenu: some View {
        Menu {
            if model.isSnoozed {
                Button("Resume notifications") { model.snooze(until: nil) }
                Divider()
            }
            Button("Snooze for 30 minutes") { model.snooze(until: .now.addingTimeInterval(30 * 60)) }
            Button("Snooze for 1 hour") { model.snooze(until: .now.addingTimeInterval(60 * 60)) }
            Button("Snooze for 4 hours") { model.snooze(until: .now.addingTimeInterval(4 * 60 * 60)) }
            Button("Snooze until tomorrow morning") { model.snooze(until: .tomorrowMorning) }
        } label: {
            Image(systemName: model.isSnoozed ? "moon.fill" : "moon")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle(active: model.isSnoozed))
        .fixedSize()
        .help(model.isSnoozed ? "Snoozed" : "Snooze notifications")
    }

    // MARK: Filter chips

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Chip(label: "All", count: model.unreadCount, selected: filter == nil) { filter = nil }
                ForEach(model.config.topics) { topic in
                    Chip(
                        label: "\(topic.emoji) \(topic.title)",
                        count: model.unreadCount(topicID: topic.id),
                        selected: filter == topic.id
                    ) { filter = topic.id }
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 10)
    }

    // MARK: Feed

    private var visibleMessages: [StoredMessage] {
        let all = filter.map { id in model.messages.filter { $0.topicID == id } } ?? model.messages
        return Array(all.prefix(200))
    }

    @ViewBuilder
    private var content: some View {
        let items = visibleMessages
        if model.config.topics.isEmpty {
            EmptyState(
                symbol: "bell.badge",
                title: "No topics yet",
                detail: "Subscribe to an ntfy topic to start getting notifications.",
                buttonTitle: "Add a Topic…",
                action: showSettings
            )
        } else if items.isEmpty {
            EmptyState(
                symbol: "tray",
                title: "No messages yet",
                detail: "New messages will show up here as they arrive."
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(DaySection.group(items)) { section in
                        Section {
                            ForEach(section.items) { item in
                                MessageRow(item: item, showTopic: filter == nil)
                                Divider().opacity(0.5)
                            }
                        } header: {
                            Text(section.title)
                                .font(.system(size: 11, weight: .semibold))
                                .textCase(.uppercase)
                                .kerning(0.5)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(.bar)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { feedHeight = $0 }
            }
            // Shrink to fit a short feed; scroll once it's taller than the cap.
            .frame(height: min(max(feedHeight, 80), Self.maxFeedHeight))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let flash = model.flash {
                Text(flash).lineLimit(1).truncationMode(.tail)
            } else {
                Button("Mark All as Read") { model.markAllRead(topicID: filter) }
                    .disabled((filter.map(model.unreadCount(topicID:)) ?? model.unreadCount) == 0)
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func showSettings() {
        // The popover is the key window here; it doesn't close by itself when Settings opens.
        NSApp.keyWindow?.close()
        NSApp.activate()
        openSettings()
    }
}

// MARK: - Pieces

private struct ConnectionSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let (color, text) = summary
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private var summary: (Color, String) {
        if let until = model.config.settings.snoozedUntil, model.isSnoozed {
            return (.orange, "Snoozed until \(until.formatted(date: .omitted, time: .shortened))")
        }
        let active = model.config.topics.filter { model.status(of: $0) != nil }
        guard !active.isEmpty else { return (.gray, "Not subscribed to anything") }
        let servers = Set(active.map(\.serverID))
        let statuses = servers.compactMap { model.connections.status[$0] }
        let topicsText = "\(active.count) topic\(active.count == 1 ? "" : "s")"
        for id in servers {
            if case let .failed(reason) = model.connections.status[id] {
                let host = model.server(id: id)?.displayHost ?? "Server"
                return (.red, "\(host): \(reason)")
            }
        }
        if statuses.count == servers.count && statuses.allSatisfy({ $0 == .connected }) {
            let serverText = servers.count > 1 ? " · \(servers.count) servers" : ""
            return (.green, "\(topicsText)\(serverText) · live")
        }
        return (.yellow, "Connecting…")
    }
}

private struct Chip: View {
    let label: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label).lineLimit(1)
                if count > 0 {
                    Text("\(count)").opacity(0.7).monospacedDigit()
                }
            }
            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.85))
            .background(
                Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
            )
        }
        .buttonStyle(.plain)
    }
}

struct IconButtonStyle: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(active ? Color.orange : Color.secondary)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.06))
            )
            .contentShape(Rectangle())
    }
}

private struct EmptyState: View {
    let symbol: String
    let title: String
    let detail: String
    var buttonTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .controlSize(.regular)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .frame(height: 220)
    }
}

private struct ComposeBar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("composeTopicID") private var topicIDString = ""
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?

    private var topic: Topic? {
        model.config.topics.first { $0.id.uuidString == topicIDString } ?? model.config.topics.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(model.config.topics) { topic in
                        Button("\(topic.emoji) \(topic.title)") { topicIDString = topic.id.uuidString }
                    }
                } label: {
                    Text(topic.map { "\($0.emoji) \($0.title)" } ?? "Topic")
                }
                .menuStyle(.button)
                .fixedSize()
                .controlSize(.small)

                TextField("Publish a message…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: sending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 20))
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
                .disabled(!canSend)
                .help("Publish")
            }
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var canSend: Bool {
        !sending && topic != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend, let topic else { return }
        let message = text
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                try await model.publish(message, to: topic.id)
                text = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct DaySection: Identifiable {
    var id: Date
    var title: String
    var items: [StoredMessage]

    static func group(_ items: [StoredMessage]) -> [DaySection] {
        let calendar = Calendar.current
        var sections: [DaySection] = []
        for item in items {
            let day = calendar.startOfDay(for: item.date)
            if sections.last?.id == day {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append(DaySection(id: day, title: title(for: day, calendar: calendar), items: [item]))
            }
        }
        return sections
    }

    private static func title(for day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

extension Date {
    static var tomorrowMorning: Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now
        return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
