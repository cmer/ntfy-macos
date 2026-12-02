import AppKit
import SwiftUI
import Testing
@testable import NtfyClient

/// Renders the app's real views with sample data, for the App Store screenshots.
/// Skipped unless SCREENSHOTS is set: `make screenshots` (see Scripts/screenshots/).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SCREENSHOTS"] != nil))
struct ScreenshotRenderer {
    @Test func render() throws {
        let out = URL.temporaryDirectory.appending(path: "screenshots", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let model = Self.sampleModel()

        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            try snapshot(PopoverView().background(Color(nsColor: .windowBackgroundColor)).environment(model), width: 380, dark: dark, to: out.appending(path: "popover-\(suffix).png"))
            try snapshot(FakeSettingsWindow(tab: 0) { TopicsSettingsView() }.environment(model), width: 720, dark: dark,
                         to: out.appending(path: "settings-topics-\(suffix).png"))
            try snapshot(FakeSettingsWindow(tab: 1) { ServersSettingsView() }.environment(model), width: 720, dark: dark,
                         to: out.appending(path: "settings-servers-\(suffix).png"))
        }
        for state in [AppModel.IconState.idle, .alert] {
            let image = MenuBarImage.image(for: state)
            try snapshot(Image(nsImage: image).renderingMode(.template).foregroundStyle(.black).padding(2), width: nil, dark: false,
                         to: out.appending(path: "menubar-\(state == .alert ? "alert" : "idle").png"))
        }
        print("SCREENSHOTS \(out.path)")
    }

    private func snapshot(_ view: some View, width: CGFloat?, dark: Bool, to url: URL) throws {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = KeyWindow(contentRect: NSRect(x: 200, y: 200, width: width ?? 100, height: 600), styleMask: [.borderless],
                               backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: .now.addingTimeInterval(0.8))
        let fitting = host.fittingSize
        let size = NSSize(width: width ?? fitting.width, height: fitting.height)
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        RunLoop.main.run(until: .now.addingTimeInterval(0.8))
        host.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        Self.patchControls(in: host, dark: dark)
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        window.orderOut(nil)
    }

    /// `cacheDisplay` can't draw vibrant selection backgrounds or a switch's on state, so
    /// replace them with hand-drawn stand-ins before rendering.
    private static func patchControls(in view: NSView, dark: Bool) {
        for sub in view.subviews { patchControls(in: sub, dark: dark) }
        if let effect = view as? NSVisualEffectView, effect.material == .selection, let row = effect.superview {
            effect.isHidden = true
            let fill = FilledView(frame: effect.frame, color: NSColor.black.withAlphaComponent(dark ? 0 : 0.08),
                                  overlay: dark ? NSColor.white.withAlphaComponent(0.1) : nil)
            row.addSubview(fill, positioned: .below, relativeTo: row.subviews.first)
        }
        if let toggle = view as? NSSwitch, let parent = toggle.superview {
            toggle.isHidden = true
            parent.addSubview(SwitchImage(frame: toggle.frame, on: toggle.state == .on, dark: dark))
        }
    }

    // MARK: Sample data

    static func sampleModel() -> AppModel {
        let directory = URL.temporaryDirectory.appending(path: "screenshot-data-\(UUID().uuidString)")
        let persistence = Persistence(directory: directory)

        let ntfy = Server(name: "ntfy.sh", baseURL: "https://ntfy.sh")
        let home = Server(name: "Home lab", baseURL: "https://ntfy.home.arpa", auth: .basic, username: "admin")
        let past = Date.now.addingTimeInterval(-30 * 86400)
        let deploys = Topic(serverID: ntfy.id, name: "acme-deploys-7Qk2", displayName: "Deploys", emoji: "🚀", subscribedAt: past)
        let uptime = Topic(serverID: ntfy.id, name: "acme-uptime-Hd93", displayName: "Uptime", emoji: "📈", minPriority: 2,
                           sound: "Glass", subscribedAt: past)
        let backups = Topic(serverID: home.id, name: "backups", displayName: "Backups", emoji: "💾", sound: "Tink", subscribedAt: past)
        let house = Topic(serverID: home.id, name: "house", displayName: "Home", emoji: "🏠", sound: "Purr", subscribedAt: past)
        let config = Config(servers: [home, ntfy], topics: [deploys, uptime, backups, house], settings: AppSettings())
        persistence.save(config)

        let now = Int(Date.now.timeIntervalSince1970)
        var counter = 0
        func message(_ topic: Topic, ago: Int, title: String, body: String, tags: [String] = [], priority: Int? = nil,
                     actions: [NtfyMessage.Action]? = nil, read: Bool = true) -> StoredMessage {
            counter += 1
            let msg = NtfyMessage(id: "sample\(counter)", time: now - ago, event: "message", topic: topic.name, message: body,
                                  title: title, tags: tags, priority: priority, actions: actions)
            return StoredMessage(serverID: topic.serverID, topicID: topic.id, message: msg, read: read)
        }
        let logs = NtfyMessage.Action(action: "view", label: "Open logs", url: "https://example.com/logs")
        let retry = NtfyMessage.Action(action: "http", label: "Retry", url: "https://example.com/retry", method: "POST")
        let messages = [
            message(deploys, ago: 60, title: "Deploy failed: api-production", body: "Migration 2024_11_30_add_index timed out after 300s.",
                    tags: ["x", "api"], priority: 4, actions: [logs, retry], read: false),
            message(house, ago: 6 * 60, title: "Someone's at the front door", body: "Motion detected by the porch camera.",
                    tags: ["door"], priority: 3, read: false),
            message(uptime, ago: 22 * 60, title: "status.acme.dev is back up", body: "It was down for 2 min 14 s.",
                    tags: ["white_check_mark"]),
            message(deploys, ago: 48 * 60, title: "Deployed web-production", body: "v2.14.0 is live. Build took 1 min 42 s.",
                    tags: ["rocket", "web"]),
            message(backups, ago: 3 * 3600, title: "Nightly backup complete", body: "142 GB in 18 min, 0 errors.",
                    tags: ["floppy_disk"]),
            message(house, ago: 5 * 3600, title: "Freezer temperature normal", body: "Back to −18 °C after the door was left open.",
                    tags: ["thermometer"], priority: 2),
            message(uptime, ago: 26 * 3600, title: "TLS certificate renews in 14 days", body: "acme.dev, issued by Let's Encrypt.",
                    tags: ["lock"], priority: 2),
            message(backups, ago: 29 * 3600, title: "Weekly restore test passed", body: "Restored 1,204 files and verified checksums.",
                    tags: ["tada"]),
        ]
        persistence.save(messages)

        let model = AppModel(persistence: persistence)
        model.connections.overrideStatus([ntfy.id: .connected, home.id: .connected])
        return model
    }
}

private final class FilledView: NSView {
    let color: NSColor
    init(frame: NSRect, color: NSColor, overlay: NSColor?) {
        self.color = overlay ?? color
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

private final class SwitchImage: NSView {
    let on: Bool
    let dark: Bool
    init(frame: NSRect, on: Bool, dark: Bool) {
        self.on = on
        self.dark = dark
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: 0.5, dy: 0.5)
        (on ? NSColor.controlAccentColor : NSColor(white: dark ? 0.35 : 0.85, alpha: 1)).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        let knobSize = track.height - 2
        let knob = NSRect(x: on ? track.maxX - knobSize - 1 : track.minX + 1, y: track.minY + 1, width: knobSize, height: knobSize)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knob).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The Settings window's toolbar, drawn by hand because the views are rendered
/// outside a real Settings scene.
private struct FakeSettingsWindow<Content: View>: View {
    let tab: Int
    @ViewBuilder var content: Content

    private let tabs = [("Topics", "number"), ("Servers", "server.rack"), ("General", "gearshape")]

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                             Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { color in
                        Circle().fill(color).frame(width: 12, height: 12)
                    }
                    Spacer()
                }
                .padding(.leading, 20)
                .padding(.top, 18)
                VStack(spacing: 6) {
                    Text(tabs[tab].0).font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 4) {
                        ForEach(tabs.indices, id: \.self) { index in
                            VStack(spacing: 3) {
                                Image(systemName: tabs[index].1).font(.system(size: 17)).frame(height: 22)
                                Text(tabs[index].0).font(.system(size: 11))
                            }
                            .frame(width: 64, height: 48)
                            .foregroundStyle(index == tab ? Color.accentColor : .secondary)
                            .background(index == tab ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 7))
                        }
                    }
                }
                .padding(.top, 10)
            }
            .frame(height: 96, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            content
                .frame(width: 720, height: 520)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 720)
    }
}
