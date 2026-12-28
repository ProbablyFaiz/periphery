import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private enum Keys {
        static let alwaysOnTop = "alwaysOnTop"
        static let locked = "lockPosition"
        static let hidden = "widgetHidden"
    }

    private let store = CalendarStore()
    private let stats = SystemStatsStore()
    private lazy var rex = RexStore(config: { [weak self] in self?.store.config.rex })
    private lazy var notion = NotionStore(config: { [weak self] in self?.store.config.notion })
    private lazy var weather = WeatherStore(config: { [weak self] in self?.store.config.weather })
    private var panel: WidgetPanel!
    private var statusItem: NSStatusItem!
    private let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.start()
        weather.start()
        stats.start()
        rex.start()
        notion.start()

        panel = WidgetPanel(rootView: WidgetView(
            store: store, weather: weather, stats: stats, rex: rex, notion: notion,
            refresh: { [weak self] in self?.refreshAll() },
            openConfig: { [weak self] in self?.openConfig() }))
        panel.delegate = self
        panel.apply(alwaysOnTop: defaults.bool(forKey: Keys.alwaysOnTop), locked: defaults.bool(forKey: Keys.locked))
        PanelPlacement.restore(panel, preferredDisplay: store.config.display)
        if !defaults.bool(forKey: Keys.hidden) { panel.orderFrontRegardless() }
        // Don't let a text field grab focus on launch; fields only focus when clicked.
        panel.initialFirstResponder = nil
        DispatchQueue.main.async { [weak self] in self?.panel.makeFirstResponder(nil) }

        setUpStatusItem()
        setUpMainMenu()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(userMovedPanel), name: WidgetPanel.userMovedNotification, object: nil)
        nc.addObserver(self, selector: #selector(screensChanged),
                       name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    // MARK: Window tracking

    @objc private func userMovedPanel() { PanelPlacement.save(panel) }

    func windowDidEndLiveResize(_ notification: Notification) { PanelPlacement.save(panel) }

    @objc private func screensChanged() {
        // Give macOS a beat to finish shuffling windows after a display (dis)connects.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if PanelPlacement.needsRestore(panel) {
                PanelPlacement.restore(panel, preferredDisplay: store.config.display)
            }
        }
    }

    @objc private func systemDidWake() { refreshAll() }

    /// Everything that fetches from the network or another process. System stats poll fast
    /// enough not to need it.
    private func refreshAll() {
        Task { await store.refresh() }
        Task { await weather.refresh() }
        Task { await rex.refresh() }
        Task { await notion.refresh() }
    }

    // MARK: Main menu

    /// Text-editing shortcuts (⌘A/C/V/X/Z) are dispatched through the main menu's Edit items, so
    /// even a menu-bar-only app needs one. Without it, ⌘A does nothing in the launch box, and
    /// dictation tools that insert text by pasting (Wispr Flow) silently fail.
    private func setUpMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Periphery", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Periphery")
            ?? NSImage(systemSymbolName: "calendar", accessibilityDescription: "Periphery")
        image?.isTemplate = true
        statusItem.button?.image = image
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        add(menu, defaults.bool(forKey: Keys.hidden) ? "Show Widget" : "Hide Widget", #selector(toggleHidden))
        add(menu, "Refresh Now", #selector(refreshNow), key: "r")
        menu.addItem(.separator())

        add(menu, "Always on Top", #selector(toggleAlwaysOnTop)).state = defaults.bool(forKey: Keys.alwaysOnTop) ? .on : .off
        add(menu, "Lock Position", #selector(toggleLocked)).state = defaults.bool(forKey: Keys.locked) ? .on : .off

        let displays = NSMenu()
        for screen in NSScreen.screens {
            let item = add(displays, screen.localizedName, #selector(moveToDisplay(_:)))
            item.representedObject = screen.localizedName
            item.state = panel.screen == screen ? .on : .off
        }
        let displaysItem = NSMenuItem(title: "Move to Display", action: nil, keyEquivalent: "")
        displaysItem.submenu = displays
        menu.addItem(displaysItem)
        add(menu, "Reset Position", #selector(resetPosition))
        menu.addItem(.separator())

        add(menu, "Open Config…", #selector(openConfig), key: ",")
        add(menu, "Launch at Login", #selector(toggleLaunchAtLogin)).state =
            SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add(menu, "Quit Periphery", #selector(NSApplication.terminate(_:)), key: "q").target = NSApp
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func toggleHidden() {
        let hide = !defaults.bool(forKey: Keys.hidden)
        defaults.set(hide, forKey: Keys.hidden)
        if hide { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }

    /// Clicking the app in the Dock or Finder while it's already running brings a hidden widget back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if defaults.bool(forKey: Keys.hidden) { toggleHidden() } else { panel.orderFrontRegardless() }
        return false
    }

    @objc private func refreshNow() { refreshAll() }

    @objc private func toggleAlwaysOnTop() {
        defaults.set(!defaults.bool(forKey: Keys.alwaysOnTop), forKey: Keys.alwaysOnTop)
        applyPanelPrefs()
    }

    @objc private func toggleLocked() {
        defaults.set(!defaults.bool(forKey: Keys.locked), forKey: Keys.locked)
        applyPanelPrefs()
    }

    private func applyPanelPrefs() {
        panel.apply(alwaysOnTop: defaults.bool(forKey: Keys.alwaysOnTop), locked: defaults.bool(forKey: Keys.locked))
    }

    @objc private func moveToDisplay(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        PanelPlacement.placeDefault(panel, on: PanelPlacement.screen(named: name))
    }

    @objc private func resetPosition() {
        PanelPlacement.placeDefault(panel, on: store.config.display.flatMap(PanelPlacement.screen(named:)) ?? panel.screen)
    }

    @objc func openConfig() {
        ConfigStore.ensureExists()
        let url = ConfigStore.url
        let workspace = NSWorkspace.shared
        // Preference order: `editor` from the config (app name or bundle id), the system default
        // for .json, then known editors. Anything not actually on disk is skipped, since Launch
        // Services can point at a deleted app, which makes a plain `open` fail silently.
        var candidates: [URL] = []
        if let editor = store.config.editor, !editor.isEmpty {
            if let byID = workspace.urlForApplication(withBundleIdentifier: editor) {
                candidates.append(byID)
            } else {
                let name = editor.hasSuffix(".app") ? editor : editor + ".app"
                candidates += ["/Applications", "\(NSHomeDirectory())/Applications"].map { URL(fileURLWithPath: $0).appending(path: name) }
            }
        }
        if let systemDefault = workspace.urlForApplication(toOpen: url) { candidates.append(systemDefault) }
        candidates += ["com.todesktop.230313mzl4w4u92", "com.sublimetext.4", "com.apple.TextEdit"]
            .compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }

        guard let app = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            workspace.activateFileViewerSelecting([url])
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        workspace.open([url], withApplicationAt: app, configuration: configuration) { _, error in
            guard error != nil else { return }
            Task { @MainActor in NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }
}
