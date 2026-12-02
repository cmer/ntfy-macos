import AppKit
import SwiftUI

struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        Image(nsImage: MenuBarImage.image(for: model.iconState))
    }
}

enum MenuBarImage {
    static func image(for state: AppModel.IconState) -> NSImage {
        switch state {
        case .idle: symbol("bell")
        case .unread: symbol("bell.badge")
        case .snoozed: symbol("bell.slash")
        case .alert: alertImage()
        }
    }

    private static func symbol(_ name: String) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "ntfy Client")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// A bell with a red dot. Not a template, so it's drawn by hand in the
    /// menu bar's text color (the handler runs at draw time with the bar's appearance).
    private static func alertImage() -> NSImage {
        let bell = symbol("bell")
        let size = NSSize(width: bell.size.width + 2, height: bell.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            let bellRect = NSRect(origin: .zero, size: bell.size)
            bell.draw(in: bellRect)
            NSColor.labelColor.set()
            bellRect.fill(using: .sourceAtop)

            let diameter: CGFloat = 6.5
            let dot = NSRect(x: size.width - diameter, y: size.height - diameter, width: diameter, height: diameter)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.25, dy: -1.25)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "ntfy Client: unread alert"
        return image
    }
}
