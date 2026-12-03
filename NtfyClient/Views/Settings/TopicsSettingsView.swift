import AppKit
import SwiftUI

struct TopicsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Topic.ID?
    @State private var showingAdd = false
    @State private var confirmRemove = false

    var body: some View {
        MasterDetail(canRemove: selection != nil, onAdd: { showingAdd = true }, onRemove: { confirmRemove = true }) {
            List(selection: $selection) {
                ForEach(model.config.servers) { server in
                    let topics = model.topics(on: server.id)
                    if !topics.isEmpty {
                        Section(server.displayName) {
                            ForEach(topics) { topic in
                                TopicListRow(topic: topic).tag(topic.id)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        } detail: {
            if let selection, let topic = model.topic(id: selection) {
                TopicDetailView(topic: Binding(get: { model.topic(id: selection) ?? topic }, set: { model.updateTopic($0) }))
                    .id(selection)
            } else {
                ContentUnavailableView {
                    Label("No Topic Selected", systemImage: "number")
                } description: {
                    Text("Select a topic, or click + to subscribe to one.")
                } actions: {
                    Button("Add Topic…") { showingAdd = true }
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddTopicSheet { selection = $0 }
        }
        .confirmationDialog(
            "Unsubscribe from \(selection.flatMap(model.topic(id:))?.title ?? "this topic")?",
            isPresented: $confirmRemove
        ) {
            Button("Unsubscribe", role: .destructive) {
                if let selection { model.removeTopic(id: selection) }
                selection = model.config.topics.first?.id
            }
        } message: {
            Text(model.config.settings.iCloudSync
                ? "It will be removed from all your Macs, along with its messages. To stop it only here, set “On this Mac” to “Always off”."
                : "Its messages will be removed from history.")
        }
        .onAppear {
            if selection == nil { selection = model.config.topics.first?.id }
        }
    }
}

private struct TopicListRow: View {
    @Environment(AppModel.self) private var model
    let topic: Topic

    var body: some View {
        HStack(spacing: 8) {
            Text(topic.emoji).font(.system(size: 15))
            VStack(alignment: .leading, spacing: 1) {
                Text(topic.title).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            StatusDot(status: model.status(of: topic))
        }
        .opacity(topic.isActive ? 1 : 0.55)
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        if !topic.isActive { return topic.enabled ? "Off on this Mac" : "Paused" }
        if !topic.enabled { return "Only on this Mac" }
        if let until = topic.mutedUntil, topic.isMuted() {
            return until == .distantFuture ? "Muted" : "Muted until \(until.formatted(date: .omitted, time: .shortened))"
        }
        return topic.name
    }
}

struct TopicDetailView: View {
    @Environment(AppModel.self) private var model
    @Binding var topic: Topic

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Text(topic.emoji.isEmpty ? "🔔" : topic.emoji)
                        .font(.system(size: 22))
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic.title).font(.headline)
                        Text(topicURL).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    statusLabel
                }
            }

            Section("Subscription") {
                Picker("Server", selection: $topic.serverID) {
                    ForEach(model.config.servers) { Text($0.displayName).tag($0.id) }
                }
                TextField("Topic", text: $topic.name)
                if !NtfyAPI.isValidTopic(topic.name) {
                    Text("Use 1–64 letters, numbers, dashes or underscores.").font(.caption).foregroundStyle(.red)
                }
                TextField("Display name", text: $topic.displayName, prompt: Text(topic.name))
                TextField("Emoji", text: $topic.emoji)
                Toggle("Subscribed", isOn: $topic.enabled)
                if model.config.settings.iCloudSync {
                    Picker("On this Mac", selection: $topic.enabledHere) {
                        Text("Same as other Macs").tag(Bool?.none)
                        Divider()
                        Text("Always on").tag(Bool?.some(true))
                        Text("Always off").tag(Bool?.some(false))
                    }
                }
            }

            Section {
                Toggle("Show notifications", isOn: $topic.showNotifications)
                Picker("Minimum priority", selection: $topic.minPriority) {
                    ForEach(1...5, id: \.self) { Text("\($0) · \(Priority.label($0))").tag($0) }
                }
                SoundPicker(title: "Sound", selection: $topic.sound)
                SoundPicker(title: "Alert sound", selection: $topic.alertSound)
                Toggle("Urgent messages break through Focus", isOn: $topic.timeSensitive)
                LabeledContent("Mute") { muteMenu }
            } header: {
                Text("Delivery")
            } footer: {
                Text("Messages below the minimum priority are kept in history without a notification. The alert sound plays for priority 4–5 and for messages tagged x, rotating_light, no_entry, sos, skull, fire or stop_sign.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!topic.enabled && !topic.isActive)
        }
        .formStyle(.grouped)
    }

    private var topicURL: String {
        let host = model.server(id: topic.serverID)?.url?.absoluteString ?? "?"
        return "\(host)/\(topic.name)"
    }

    @ViewBuilder
    private var statusLabel: some View {
        let status = model.status(of: topic)
        HStack(spacing: 5) {
            StatusDot(status: status)
            Text(statusText(status)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func statusText(_ status: ConnectionManager.Status?) -> String {
        switch status {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case let .failed(reason): reason
        case nil:
            if !topic.isActive { topic.enabled ? "Off on this Mac" : "Paused" }
            else if !NtfyAPI.isValidTopic(topic.name) { "Invalid topic name" }
            else { "Not connected" }
        }
    }

    private var muteMenu: some View {
        Menu(muteTitle) {
            Button("For 1 hour") { topic.mutedUntil = .now.addingTimeInterval(3600) }
            Button("For 8 hours") { topic.mutedUntil = .now.addingTimeInterval(8 * 3600) }
            Button("Until tomorrow morning") { topic.mutedUntil = .tomorrowMorning }
            Button("Until I unmute") { topic.mutedUntil = .distantFuture }
            if topic.isMuted() {
                Divider()
                Button("Unmute") { topic.mutedUntil = nil }
            }
        }
        .fixedSize()
    }

    private var muteTitle: String {
        guard let until = topic.mutedUntil, topic.isMuted() else { return "Not muted" }
        if until == .distantFuture { return "Muted" }
        return "Until \(until.formatted(date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened))"
    }
}

private struct SoundPicker: View {
    let title: String
    @Binding var selection: String

    var body: some View {
        HStack {
            Picker(title, selection: $selection) {
                ForEach(SoundName.all, id: \.self) { Text($0).tag($0) }
            }
            Button {
                play()
            } label: {
                Image(systemName: "speaker.wave.2")
            }
            .buttonStyle(.borderless)
            .disabled(selection == SoundName.none)
            .help("Preview")
        }
        .onChange(of: selection) { play() }
    }

    private func play() {
        switch selection {
        case SoundName.none: break
        case SoundName.systemDefault: NSSound.beep()
        default: NSSound(named: selection)?.play()
        }
    }
}

struct AddTopicSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var onAdd: (Topic.ID) -> Void

    @State private var serverID: Server.ID?
    @State private var name = ""
    @State private var displayName = ""
    @State private var emoji = "🔔"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Subscribe to a Topic").font(.title3.weight(.semibold))

            Form {
                Picker("Server", selection: $serverID) {
                    ForEach(model.config.servers) { Text($0.displayName).tag(Optional($0.id)) }
                }
                HStack {
                    TextField("Topic", text: $name, prompt: Text("my-alerts"))
                    Button("Generate") { name = NtfyAPI.randomTopicName() }
                        .help("Generate a name nobody can guess")
                }
                TextField("Display name", text: $displayName, prompt: Text("Optional"))
                TextField("Emoji", text: $emoji)
            }

            Text(hint)
                .font(.caption)
                .foregroundStyle(error == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Subscribe", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(error != nil || name.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { serverID = serverID ?? model.config.servers.first?.id }
    }

    private var error: String? {
        let name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return nil }
        if !NtfyAPI.isValidTopic(name) { return "Use 1–64 letters, numbers, dashes or underscores." }
        if model.config.topics.contains(where: { $0.serverID == serverID && $0.name == name }) {
            return "You're already subscribed to this topic."
        }
        return nil
    }

    private var hint: String {
        if let error { return error }
        if model.server(id: serverID ?? UUID())?.displayHost == "ntfy.sh" {
            return "Topics on ntfy.sh are public: anyone who knows the name can read and publish. Use a name nobody can guess."
        }
        return "Only messages published from now on will show up."
    }

    private func add() {
        guard let serverID, error == nil else { return }
        let topic = Topic(
            serverID: serverID,
            name: name.trimmingCharacters(in: .whitespaces),
            displayName: displayName.trimmingCharacters(in: .whitespaces),
            emoji: emoji.isEmpty ? "🔔" : emoji
        )
        model.addTopic(topic)
        onAdd(topic.id)
        dismiss()
    }
}
