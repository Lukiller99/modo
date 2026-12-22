import AppKit
import ModoKit
import SwiftUI

@main
struct ModoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    /// If the app is opened as the fan helper (with administrator permissions), it does only that and exits
    init() { FanHelper.runIfRequested() }

    // No windows: Modo lives only in the menu bar (LSUIElement); the Control panel opens separately
    var body: some Scene { Settings { EmptyView() } }
}

/// The menu bar icons (widgets). Each widget is an NSStatusItem with its NSPopover anchored: it appears flush against the edge
/// of the bar, right below the icon, and closes when you click outside. Right click: Control panel and Quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let store = ModoStore()
    let stats = StatsStore()
    private let settings = AppSettings.shared
    private var items: [WidgetKind: NSStatusItem] = [:]
    private var popovers: [WidgetKind: NSPopover] = [:]
    private var timer: Timer?
    private var lastStats = Date.distantPast
    /// What each icon shows right now, so it is only drawn again when that changes
    private var drawn: [WidgetKind: String] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A single copy: if another Modo is already open, this one closes (two copies would duplicate the menu bar widgets).
        // If they start at the same time, the one with the lowest process number stays. Development screenshots don't count.
        if ProcessInfo.processInfo.environment["MODO_SNAPSHOT"] == nil, let id = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier < me && !$0.isTerminated }) {
                NSApp.terminate(nil)
                return
            }
        }
        settings.apply()
        PanelController.shared.configure(store: store, stats: stats)
        store.onSwitched = { [weak self] in self?.closePopovers() }
        PanelController.shared.onShow = { [weak self] in self?.closePopovers() }
        if let dir = ProcessInfo.processInfo.environment["MODO_SNAPSHOT"] { Task { await Snapshot.run(store: store, stats: stats, dir: dir) }; return }

        Task { await store.load(); await store.monitor() }
        stats.onSettingsChange = { [weak self] in self?.rebuildItems() }
        settings.onChange = { [weak self] in self?.rebuildItems() }
        stats.refresh()
        // If an earlier version left the fan fixed on manual and no curve is active now, put it back on automatic
        if FanProfiles.shared.active == .automatico { FanProfiles.restoreAutomaticOnQuit(fans: stats.fans) }
        rebuildItems()
        PermissionsModel.shared.watch(scriptPath: store.scriptPath)
        PermissionsModel.shared.onboardIfNeeded { PanelController.shared.show(.permisos) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        FanProfiles.restoreAutomaticOnQuit(fans: stats.fans)
    }

    // MARK: - Menu bar icons

    /// Creates one icon per active widget. macOS puts each new icon to the left of the previous one,
    /// so they are created in reverse so that the panel's order reads left to right.
    private func rebuildItems() {
        closePopovers()
        for item in items.values { NSStatusBar.system.removeStatusItem(item) }
        items = [:]; drawn = [:]
        for kind in stats.active.reversed() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
            item.button?.target = self
            item.button?.action = #selector(clicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            items[kind] = item
        }
        updateImages()
    }

    private func tick() {
        updateModesIcon()
        FanProfiles.shared.tick(stats: stats)
        guard Date().timeIntervalSince(lastStats) >= settings.statsInterval else { return }
        lastStats = Date()
        stats.refresh()
        updateImages()
    }

    private func updateImages() {
        // Colors depend on light/dark and the image on the screen's scale; a settings change goes through rebuildItems, which clears `drawn`
        let context = "\(NSApp.effectiveAppearance.name.rawValue)|\(NSScreen.main?.backingScaleFactor ?? 2)"
        for (kind, item) in items {
            if kind == .modes { updateModesIcon(); continue }
            let key = WidgetBarView(kind: kind, reading: stats.reading).contentKey + "|" + context
            guard drawn[kind] != key else { continue }
            drawn[kind] = key
            item.button?.image = widgetMenuBarImage(kind, reading: stats.reading, compact: settings.statsStyle == .compacto, padding: settings.statsSpacing.padding, look: settings.widgetLook)
        }
    }

    /// The same zigzag as the app icon, as a "template" image; thicker when a mode is active
    static func zigzagIcon(bold: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let z = NSBezierPath()
            z.move(to: NSPoint(x: 11.2, y: 16)); z.line(to: NSPoint(x: 6.6, y: 9.4)); z.line(to: NSPoint(x: 11.6, y: 9.4)); z.line(to: NSPoint(x: 7, y: 2.2))
            z.lineWidth = bold ? 2.3 : 1.6; z.lineJoinStyle = .round; z.lineCapStyle = .round
            NSColor.black.setStroke(); z.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Modo"
        return image
    }

    /// The icon gets thicker and shows the name when a mode is active
    private func updateModesIcon() {
        guard let button = items[.modes]?.button else { return }
        let active = store.current != nil
        let showName = active && settings.showModeName
        let key = "\(active)|\(showName)|\(store.current ?? "")"
        guard drawn[.modes] != key else { return }
        drawn[.modes] = key
        button.image = Self.zigzagIcon(bold: active)
        button.imagePosition = showName ? .imageLeading : .imageOnly
        button.title = showName ? " \(store.current ?? "")" : ""
    }

    // MARK: - Paneles

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let raw = sender.identifier?.rawValue, let kind = WidgetKind(rawValue: raw) else { return }
        if NSApp.currentEvent?.type == .rightMouseUp { showContextMenu(for: kind, button: sender); return }
        let popover = popover(for: kind)
        if popover.isShown { popover.performClose(sender); return }
        closePopovers()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)   // below the icon
        popover.contentViewController?.view.window?.makeKey()
    }

    private func popover(for kind: WidgetKind) -> NSPopover {
        if let existing = popovers[kind] { return existing }
        let popover = NSPopover()
        popover.behavior = .transient          // closes when you click elsewhere
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: WidgetPopoverView(kind: kind, store: store, stats: stats))
        host.sizingOptions = [.preferredContentSize]   // the window fits the content
        popover.contentViewController = host
        popovers[kind] = popover
        return popover
    }

    private func closePopovers() { for popover in popovers.values where popover.isShown { popover.performClose(nil) } }

    func popoverDidShow(_ notification: Notification) { track(notification, open: true) }
    /// A closed panel is thrown away: kept in memory it would go on updating (and animating) without anyone seeing it
    func popoverDidClose(_ notification: Notification) {
        track(notification, open: false)
        guard let popover = notification.object as? NSPopover, let kind = popovers.first(where: { $0.value === popover })?.key else { return }
        popovers[kind] = nil
        DispatchQueue.main.async { popover.contentViewController = nil }      // once AppKit has finished closing it
    }
    private func track(_ notification: Notification, open: Bool) {
        guard let popover = notification.object as? NSPopover, let kind = popovers.first(where: { $0.value === popover })?.key else { return }
        PopoverTracker.shared.set(kind, open: open)
    }

    // MARK: - Clic derecho

    private func showContextMenu(for kind: WidgetKind, button: NSStatusBarButton) {
        let menu = NSMenu()
        let panel = NSMenuItem(title: L("Panel de control…"), action: #selector(openPanel), keyEquivalent: "")
        panel.target = self
        let quit = NSMenuItem(title: L("Salir de Modo"), action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(panel); menu.addItem(.separator()); menu.addItem(quit)
        items[kind]?.menu = menu
        button.performClick(nil)
        items[kind]?.menu = nil
    }

    @objc private func openPanel() { PanelController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
}
