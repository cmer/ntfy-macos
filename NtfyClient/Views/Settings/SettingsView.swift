import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    var body: some View {
        TabView {
            TopicsSettingsView()
                .tabItem { Label("Topics", systemImage: "number") }
            ServersSettingsView()
                .tabItem { Label("Servers", systemImage: "server.rack") }
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 720, height: 520)
    }
}

/// A list on the left with +/− buttons, detail on the right.
struct MasterDetail<List: View, Detail: View>: View {
    var canRemove: Bool
    var onAdd: () -> Void
    var onRemove: () -> Void
    @ViewBuilder var list: List
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                list
                Divider()
                HStack(spacing: 0) {
                    Button(action: onAdd) { Image(systemName: "plus").frame(width: 26, height: 22) }
                    Button(action: onRemove) { Image(systemName: "minus").frame(width: 26, height: 22) }
                        .disabled(!canRemove)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .frame(width: 230)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct StatusDot: View {
    let status: ConnectionManager.Status?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .help(help)
    }

    private var color: Color {
        switch status {
        case .connected: .green
        case .connecting: .yellow
        case .failed: .red
        case nil: .gray.opacity(0.5)
        }
    }

    private var help: String {
        switch status {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case let .failed(reason): reason
        case nil: "Not subscribed"
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var confirmClear = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                if let loginError {
                    Text(loginError).font(.callout).foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Sync with iCloud", isOn: Binding(get: { model.config.settings.iCloudSync }, set: { model.setCloudSync($0) }))
                    .disabled(!CloudStore.isAvailable)
            } header: {
                Text("iCloud")
            } footer: {
                Text(CloudStore.isAvailable
                    ? "Keeps servers and topics the same on all your Macs. Passwords, tokens, mutes and history stay on each Mac."
                    : "Not available in this build: it isn't signed for iCloud.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                LabeledContent("Permission") {
                    Text(permissionText).foregroundStyle(model.notifier.authorization == .denied ? .red : .secondary)
                }
                HStack {
                    Button("Open Notification Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                    Button("Send Test Notification") { model.sendTestNotification() }
                }
            }

            Section("History") {
                Picker("Keep", selection: $model.config.settings.historyLimit) {
                    ForEach([100, 250, 500, 1000, 2000], id: \.self) { Text("\($0) messages").tag($0) }
                }
                LabeledContent("Stored") {
                    HStack {
                        Text("\(model.messages.count) messages").foregroundStyle(.secondary)
                        Button("Clear History…", role: .destructive) { confirmClear = true }
                            .disabled(model.messages.isEmpty)
                    }
                }
            }

            #if SPARKLE
            UpdatesSection()
            #endif

            Section {
                LabeledContent("Version", value: Bundle.main.versionString)
                LabeledContent("Subscribe links") {
                    Text("ntfy://ntfy.sh/your-topic").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
        .task { await model.notifier.refreshAuthorization() }
        .confirmationDialog("Delete all \(model.messages.count) messages from history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        }
    }

    private var permissionText: String {
        switch model.notifier.authorization {
        case .authorized: "Allowed"
        case .provisional: "Delivered quietly"
        case .denied: "Denied. Turn on notifications for ntfy Client in System Settings."
        default: "Not requested yet"
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        guard enabled != (service.status == .enabled) else { return }
        do {
            if enabled { try service.register() } else { try service.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            launchAtLogin = service.status == .enabled
        }
    }
}

#if SPARKLE
struct UpdatesSection: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
            Toggle("Download and install updates automatically", isOn: $updater.automaticallyDownloadsUpdates)
                .disabled(!updater.automaticallyChecksForUpdates)
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        }
    }
}
#endif

extension Bundle {
    var versionString: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
