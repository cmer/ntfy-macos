import SwiftUI

struct ServersSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Server.ID?
    @State private var confirmRemove = false

    var body: some View {
        MasterDetail(
            canRemove: selection != nil && model.config.servers.count > 1,
            onAdd: {
                selection = model.addServer(name: "", baseURL: "https://").id
            },
            onRemove: { confirmRemove = true }
        ) {
            List(model.config.servers, selection: $selection) { server in
                HStack(spacing: 8) {
                    Image(systemName: "server.rack").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(server.displayName).lineLimit(1)
                        let count = model.topics(on: server.id).count
                        Text("\(count) topic\(count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusDot(status: model.connections.status[server.id])
                }
                .padding(.vertical, 2)
                .tag(server.id)
            }
            .listStyle(.sidebar)
        } detail: {
            if let selection, let server = model.server(id: selection) {
                ServerDetailView(server: Binding(get: { model.server(id: selection) ?? server }, set: { model.updateServer($0) }))
                    .id(selection)
            } else {
                ContentUnavailableView("No Server Selected", systemImage: "server.rack")
            }
        }
        .confirmationDialog(removeTitle, isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                if let selection { model.removeServer(id: selection) }
                selection = model.config.servers.first?.id
            }
        } message: {
            if model.config.settings.iCloudSync { Text("It will be removed from all your Macs.") }
        }
        .onAppear {
            if selection == nil { selection = model.config.servers.first?.id }
        }
    }

    private var removeTitle: String {
        guard let selection, let server = model.server(id: selection) else { return "Remove server?" }
        let count = model.topics(on: selection).count
        return count == 0
            ? "Remove \(server.displayName)?"
            : "Remove \(server.displayName) and unsubscribe from its \(count) topic\(count == 1 ? "" : "s")?"
    }
}

private struct ServerDetailView: View {
    @Environment(AppModel.self) private var model
    @Binding var server: Server

    @State private var secret = ""
    @State private var secretSaved = false
    @State private var testing = false
    @State private var testResult: (ok: Bool, text: String)?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $server.name, prompt: Text(server.displayHost))
                TextField("URL", text: $server.baseURL, prompt: Text("https://ntfy.example.com"))
                if server.url == nil {
                    Text("Enter a URL like https://ntfy.sh or http://192.168.1.10:8080.").font(.caption).foregroundStyle(.red)
                }
            }

            Section("Authentication") {
                Picker("Method", selection: $server.auth) {
                    ForEach(Server.Auth.allCases) { Text($0.label).tag($0) }
                }
                if server.auth == .basic {
                    TextField("Username", text: $server.username)
                }
                if server.auth != .none {
                    HStack {
                        SecureField(server.auth == .basic ? "Password" : "Token", text: $secret, prompt: Text(server.auth == .token ? "tk_…" : ""))
                            .onSubmit(saveSecret)
                        Button(secretSaved ? "Saved" : "Save", action: saveSecret)
                            .disabled(secretSaved)
                    }
                    Text(model.config.settings.iCloudSync ? "Stored in this Mac's Keychain. Enter it on each Mac." : "Stored in your Keychain.").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    Button("Test Connection", action: test).disabled(testing || server.url == nil)
                    if testing { ProgressView().controlSize(.small) }
                    if let testResult {
                        Label(testResult.text, systemImage: testResult.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(testResult.ok ? .green : .red)
                            .lineLimit(2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            secret = Keychain.secret(for: server.id) ?? ""
            secretSaved = !secret.isEmpty
        }
        .onChange(of: secret) { secretSaved = false }
    }

    private func saveSecret() {
        model.setSecret(secret, for: server.id)
        secretSaved = true
    }

    private func test() {
        guard let base = server.url else { return }
        if !secretSaved && !secret.isEmpty { saveSecret() }
        testing = true
        testResult = nil
        let authorization = model.authorization(for: server)
        Task {
            defer { testing = false }
            do {
                try await NtfyClient().testConnection(base: base, authorization: authorization)
                testResult = (true, authorization == nil ? "Server reachable" : "Connected and signed in")
            } catch {
                testResult = (false, error.localizedDescription)
            }
        }
    }
}
