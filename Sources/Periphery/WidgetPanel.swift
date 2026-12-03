import AppKit
import SwiftUI

/// A borderless, non-activating glass panel. It never steals focus from what you're working in,
/// shows on every Space, and stays out of ⌘-Tab and Mission Control shuffles.
final class WidgetPanel: NSPanel {
    static let userMovedNotification = Notification.Name("PeripheryPanelUserMoved")

    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 720),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        appearance = NSAppearance(named: .darkAqua)
        minSize = NSSize(width: 520, height: 300)
        // The panel's app is never frontmost, and macOS suppresses tooltips for inactive apps by default.
        allowsToolTipsWhenApplicationIsInactive = true

        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 30
        // Deep tint: on an OLED the glass reads as black with a soft specular rim.
        glass.tintColor = NSColor(white: 0, alpha: 0.5)

        let host = FirstMouseHostingView(rootView: rootView)
        host.sizingOptions = []
        glass.contentView = host
        contentView = glass
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func apply(alwaysOnTop: Bool, locked: Bool) {
        level = alwaysOnTop ? .floating : .normal
        isMovable = !locked
        if locked { styleMask.remove(.resizable) } else { styleMask.insert(.resizable) }
    }
}

/// Lets the first click on a button work even when the panel isn't key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Background region that drags the window. Buttons on top keep working normally.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window, window.isMovable else { return }
            window.performDrag(with: event)
            NotificationCenter.default.post(name: WidgetPanel.userMovedNotification, object: window)
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Remembers where the user put the widget, per display, so unplugging and replugging a
/// monitor puts it back where it was.
@MainActor
enum PanelPlacement {
    private static let displayKey = "placement.display"
    private static func frameKey(_ display: String) -> String { "placement.frame.\(display)" }

    static func save(_ panel: NSPanel) {
        guard let screen = panel.screen else { return }
        let name = screen.localizedName
        var rel = panel.frame
        rel.origin.x -= screen.frame.minX
        rel.origin.y -= screen.frame.minY
        UserDefaults.standard.set(name, forKey: displayKey)
        UserDefaults.standard.set(NSStringFromRect(rel), forKey: frameKey(name))
    }

    /// Restores the saved position if the user's chosen display is connected; otherwise uses
    /// the default spot (top third of the preferred display).
    static func restore(_ panel: NSPanel, preferredDisplay: String?) {
        let chosen = UserDefaults.standard.string(forKey: displayKey) ?? preferredDisplay
        if let chosen, let screen = screen(named: chosen),
           let saved = UserDefaults.standard.string(forKey: frameKey(chosen)) {
            var f = NSRectFromString(saved)
            f.origin.x += screen.frame.minX
            f.origin.y += screen.frame.minY
            if screen.frame.intersects(f) {
                panel.setFrame(f, display: true)
                return
            }
        }
        placeDefault(panel, on: chosen.flatMap(screen(named:)) ?? preferredDisplay.flatMap(screen(named:)) ?? NSScreen.main)
    }

    static func placeDefault(_ panel: NSPanel, on screen: NSScreen?) {
        guard let screen else { return }
        let vf = screen.visibleFrame
        let margin: CGFloat = 14
        let height = (vf.height / 3).rounded() - margin
        panel.setFrame(
            NSRect(x: vf.minX + margin, y: vf.maxY - margin - height, width: vf.width - 2 * margin, height: height),
            display: true
        )
        save(panel)
    }

    static func needsRestore(_ panel: NSPanel) -> Bool {
        guard let chosen = UserDefaults.standard.string(forKey: displayKey) else { return false }
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(panel.frame) }
        return !onScreen || (screen(named: chosen) != nil && panel.screen?.localizedName != chosen)
    }

    static func screen(named name: String) -> NSScreen? {
        NSScreen.screens.first { $0.localizedName == name }
    }
}
