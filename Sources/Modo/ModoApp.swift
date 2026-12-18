import AppKit
import ModoKit
import SwiftUI

@main
struct ModoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    /// Si la app se abre como ayudante del ventilador (con permisos de administrador), hace solo eso y sale
    init() { FanHelper.runIfRequested() }

    // Sin ventanas: Modo vive solo en la barra de menú (LSUIElement); el Panel de control se abre aparte
    var body: some Scene { Settings { EmptyView() } }
}

/// Los íconos (widgets) de la barra de menú. Cada widget es un NSStatusItem con su NSPopover anclado: sale pegado al borde
/// de la barra, justo debajo del ícono, y se cierra al pulsar fuera. Clic derecho: Panel de control y Salir.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let store = ModoStore()
    let stats = StatsStore()
    private let settings = AppSettings.shared
    private var items: [WidgetKind: NSStatusItem] = [:]
    private var popovers: [WidgetKind: NSPopover] = [:]
    private var timer: Timer?
    private var lastStats = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Una sola copia: si ya hay otra de Modo abierta, esta se cierra (dos copias duplicarían los widgets de la barra).
        // Si arrancan a la vez, se queda la de número de proceso más bajo. Las capturas de desarrollo no cuentan.
        if ProcessInfo.processInfo.environment["MODO_SNAPSHOT"] == nil, let id = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier < me && !$0.isTerminated }) {
                NSApp.terminate(nil)
                return
            }
        }
        settings.apply()
        PanelController.shared.configure(store: store, stats: stats)
        PanelController.shared.onShow = { [weak self] in self?.closePopovers() }
        if let dir = ProcessInfo.processInfo.environment["MODO_SNAPSHOT"] { Task { await Snapshot.run(store: store, stats: stats, dir: dir) }; return }

        Task { await store.load(); await store.monitor() }
        stats.onSettingsChange = { [weak self] in self?.rebuildItems() }
        settings.onChange = { [weak self] in self?.rebuildItems() }
        stats.refresh()
        // Si una versión anterior dejó el ventilador fijo en manual y ahora no hay curva activa, que vuelva a automático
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

    // MARK: - Íconos de la barra

    /// Crea un ícono por widget activo. macOS pone cada ícono nuevo a la izquierda del anterior,
    /// así que se crean al revés para que el orden del panel sea de izquierda a derecha.
    private func rebuildItems() {
        closePopovers()
        for item in items.values { NSStatusBar.system.removeStatusItem(item) }
        items = [:]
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
        for (kind, item) in items {
            if kind == .modes { updateModesIcon(); continue }
            item.button?.image = widgetMenuBarImage(kind, reading: stats.reading, compact: settings.statsStyle == .compacto, padding: settings.statsSpacing.padding, look: settings.widgetLook)
        }
    }

    /// El mismo zigzag del ícono de la app, como imagen «plantilla»; más grueso cuando hay un modo activo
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

    /// El ícono se engrosa y muestra el nombre cuando hay un modo activo
    private func updateModesIcon() {
        guard let button = items[.modes]?.button else { return }
        let active = store.current != nil
        button.image = Self.zigzagIcon(bold: active)
        let showName = active && settings.showModeName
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
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)   // debajo del ícono
        popover.contentViewController?.view.window?.makeKey()
    }

    private func popover(for kind: WidgetKind) -> NSPopover {
        if let existing = popovers[kind] { return existing }
        let popover = NSPopover()
        popover.behavior = .transient          // se cierra al pulsar en otro sitio
        popover.animates = false
        popover.delegate = self
        let host = NSHostingController(rootView: WidgetPopoverView(kind: kind, store: store, stats: stats))
        host.sizingOptions = [.preferredContentSize]   // la ventana se ajusta al contenido
        popover.contentViewController = host
        popovers[kind] = popover
        return popover
    }

    private func closePopovers() { for popover in popovers.values where popover.isShown { popover.performClose(nil) } }

    func popoverDidShow(_ notification: Notification) { track(notification, open: true) }
    func popoverDidClose(_ notification: Notification) { track(notification, open: false) }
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
