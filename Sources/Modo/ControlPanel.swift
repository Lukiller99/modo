import AppKit
import ModoKit
import Observation
import SwiftUI

// MARK: - Control panel window

enum PanelSection: String, CaseIterable, Identifiable {
    case dashboard, widgets, modos, asistente, apariencia, permisos, general
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: L("Dashboard")
        case .widgets: L("Widgets")
        case .modos: L("Modos")
        case .asistente: L("Asistente")
        case .apariencia: L("Apariencia")
        case .permisos: L("Permisos")
        case .general: L("General")
        }
    }
    var subtitle: String {
        switch self {
        case .dashboard: L("Tu Mac, en vivo")
        case .widgets: L("Los íconos de la barra de menú")
        case .modos: L("Crea, edita y ordena lo que hace cada modo")
        case .asistente: L("Crea y mejora modos con inteligencia artificial")
        case .apariencia: L("Tema, color y estilo de los widgets")
        case .permisos: L("Lo que Modo necesita de macOS")
        case .general: L("Arranque, carpetas y datos de la app")
        }
    }
    var icon: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.67percent"
        case .widgets: "square.grid.2x2.fill"
        case .modos: "square.stack.3d.up.fill"
        case .asistente: "sparkles"
        case .apariencia: "paintpalette.fill"
        case .permisos: "lock.shield.fill"
        case .general: "gearshape.fill"
        }
    }
    var tint: Color {
        switch self {
        case .dashboard: Theme.cpu
        case .widgets: Theme.disk
        case .modos: Theme.accent
        case .asistente: Theme.gpu
        case .apariencia: Theme.temp
        case .permisos: Theme.good
        case .general: Color(white: 0.5)
        }
    }
    /// The sections, grouped as in the sidebar
    static let groups: [(title: String, items: [PanelSection])] = [
        (L("Sistema"), [.dashboard, .widgets]),
        (L("Modos"), [.modos, .asistente]),
        (L("Ajustes"), [.apariencia, .permisos, .general]),
    ]
}

@MainActor
@Observable
final class PanelState {
    var section: PanelSection = .dashboard
    let assistant = AssistantStore()
}

/// Whether the panel window is in view (to read heavy data only while it is being looked at)
@MainActor
@Observable
final class PanelVisibility {
    static let shared = PanelVisibility()
    var windowOpen = false
}

/// Opens (and remembers) the Control panel window. While it is open, Modo also appears in the Dock and in Cmd-Tab.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let shared = PanelController()
    let state = PanelState()
    var onShow: (() -> Void)?
    private var window: NSWindow?
    private var store: ModoStore?
    private var stats: StatsStore?

    func configure(store: ModoStore, stats: StatsStore) { self.store = store; self.stats = stats }

    func show(_ section: PanelSection? = nil) {
        guard let store, let stats else { return }
        if let section { state.section = section }
        onShow?()
        if window == nil {
            let host = NSHostingController(rootView: PanelView(store: store, stats: stats, state: state))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.title = "Modo"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.setContentSize(NSSize(width: 1120, height: 740))
            w.minSize = NSSize(width: 900, height: 600)
            w.isReleasedWhenClosed = false
            w.delegate = self
            // Remembers the size and position; the first time it is centered
            if !w.setFrameUsingName("ModoPanel") { w.center() }
            w.setFrameAutosaveName("ModoPanel")
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        PanelVisibility.shared.windowOpen = true
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        PanelVisibility.shared.windowOpen = false
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Contenido

struct PanelView: View {
    let store: ModoStore
    let stats: StatsStore
    let state: PanelState
    private let settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                topBar
                Divider()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(shortcuts)
        .tint(Theme.accent)
        .id(settings.accent)        // when the color changes, everything is redrawn
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ModoLogo(size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Modo").font(.headline)
                    Text(L("Panel de control")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(PanelSection.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            SectionLabel(group.title).padding(.horizontal, 10).padding(.bottom, 4)
                            ForEach(group.items) { section in
                                SidebarRow(section: section, selected: state.section == section, badge: badge(for: section)) { state.section = section }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)

            Spacer(minLength: 8)
            footer
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        .frame(width: 224)
        .background(Color.primary.opacity(0.04))
    }

    private func badge(for section: PanelSection) -> String? {
        section == .modos && !store.profiles.isEmpty ? "\(store.profiles.count)" : nil
    }

    /// Bottom: the active mode and the version
    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            StatusPill(text: store.current.map { L("Activo: %@", ModeStyle.pretty($0)) } ?? L("Sin modo activo"), active: store.current != nil)
            Text("Modo \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1")")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(state.section.title).font(.system(size: 17, weight: .semibold))
                Text(state.section.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            switch state.section {
            case .dashboard:
                HStack(spacing: 6) {
                    Circle().fill(Theme.good).frame(width: 7, height: 7)
                    Text(L("En vivo")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            case .modos:
                Button { store.newProfile() } label: { Label(L("Nuevo modo"), systemImage: "plus") }
                    .buttonStyle(SoftButtonStyle(tint: Theme.accent))
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 24).padding(.top, 8)
        .frame(height: 56)
    }

    @ViewBuilder
    private var detail: some View {
        switch state.section {
        case .dashboard:  DashboardPane(stats: stats)
        case .modos:      ModesPane(store: store)
        case .asistente:  AssistantPane(store: store, assistant: state.assistant) { state.section = .modos }
        case .widgets:    WidgetsPane(stats: stats)
        case .apariencia: AppearancePane(stats: stats)
        case .permisos:   PermissionsPane(store: store)
        case .general:    GeneralPane(store: store)
        }
    }

    /// ⌘1…⌘7 switch section; ⌘N creates a mode
    private var shortcuts: some View {
        ZStack {
            ForEach(Array(PanelSection.allCases.enumerated()), id: \.element) { index, section in
                Button("") { state.section = section }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button("") { state.section = .modos; store.newProfile() }
                .keyboardShortcut("n", modifiers: .command)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A sidebar row: colored icon, name and (if needed) a counter
private struct SidebarRow: View {
    let section: PanelSection
    let selected: Bool
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.icon).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(LinearGradient(colors: [section.tint.opacity(0.78), section.tint], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(section.title).font(.callout.weight(selected ? .semibold : .regular))
                Spacer(minLength: 4)
                if let badge {
                    Text(badge).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.16) : hovering ? Color.primary.opacity(0.06) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Common panel pieces

/// A scrolling panel: the column is centered and doesn't exceed a comfortable reading width
private struct PaneScroll<Content: View>: View {
    var width: CGFloat = 700
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: width, alignment: .leading)
                .padding(.vertical, 24).padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 10)
            control
        }
    }
}

// MARK: - Asistente

private struct AssistantPane: View {
    let store: ModoStore
    @Bindable var assistant: AssistantStore
    let showDraft: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L("Cuéntale qué quieres y te prepara un modo. Tú lo revisas antes de guardarlo.")).font(.callout).foregroundStyle(.secondary)
                requestCard
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(L("Con qué piensa"))
                    VStack(spacing: 10) { ForEach(AssistantProvider.allCases) { providerRow($0) } }
                }
                if assistant.provider.leavesMac {
                    Label { Text(L("Se envía tu petición, la lista de apps instaladas, los nombres de tus servicios y de tus modos a %@. Nada más.", assistant.provider.title.components(separatedBy: " (").first ?? "")).fixedSize(horizontal: false, vertical: true) }
                        icon: { Image(systemName: "paperplane") }
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(L("Todo se queda en tu Mac."), systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.vertical, 24).padding(.horizontal, 32)
            .frame(maxWidth: .infinity)
        }
        .task { await assistant.detect(); await store.loadServices() }
    }

    private var requestCard: some View {
        let editing = assistant.target != nil
        let empty = assistant.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let blocked = !assistant.isReady(assistant.provider) || assistant.phase == .working
        return VStack(alignment: .leading, spacing: 14) {
            // A new mode or an existing one?
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    targetButton(L("Modo nuevo"), symbol: "plus", selected: !editing) { assistant.target = nil }
                    targetButton(L("Editar uno"), symbol: "slider.horizontal.3", selected: editing) { assistant.target = assistant.target ?? store.profiles.first?.id }
                }
                if editing {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(store.profiles) { p in
                                Button { assistant.target = p.id } label: {
                                    Text(ModeStyle.pretty(p.id)).font(.callout.weight(assistant.target == p.id ? .semibold : .regular))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Capsule().fill(assistant.target == p.id ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.07)))
                                        .foregroundStyle(assistant.target == p.id ? Theme.accent : Color.primary)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            TextField(editing ? L("Qué quieres cambiar. Ej.: añade Spotify y no cierres el navegador") : L("Ej.: un modo para grabar vídeo: cierra lo que no uso y deja solo OBS y el navegador"),
                      text: $assistant.request, axis: .vertical)
                .textFieldStyle(.plain).font(.callout).lineLimit(4...8)
                .padding(12).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            if !editing, !assistant.ideas.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Ideas")).font(.caption).foregroundStyle(.secondary)
                    ForEach(assistant.ideas) { idea in
                        Button { assistant.request = idea.prompt } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "lightbulb").foregroundStyle(Theme.accent).font(.system(size: 12))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(idea.title).font(.callout.weight(.semibold))
                                    Text(idea.prompt).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 10) {
                switch assistant.phase {
                case .working: PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1); Text(editing ? L("Preparando los cambios…") : L("Preparando el borrador…")).font(.callout).foregroundStyle(.secondary)
                case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true)
                case .idle: if let why = assistant.missing(assistant.provider) { Text(why).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                if editing {
                    Button { assistant.propose(store: store, suggest: true, onDraft: showDraft) } label: { Label(L("Sugerir mejoras"), systemImage: "lightbulb") }
                        .buttonStyle(SoftButtonStyle(fill: true)).disabled(blocked)
                    Button { assistant.propose(store: store, onDraft: showDraft) } label: { Label(L("Hacer el cambio"), systemImage: "wand.and.stars") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(empty || blocked)
                } else {
                    Button { assistant.suggestIdeas(store: store) } label: {
                        if assistant.ideasLoading { PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1) } else { Label(L("Ideas"), systemImage: "lightbulb") }
                    }
                    .buttonStyle(SoftButtonStyle(fill: true)).disabled(blocked || assistant.ideasLoading)
                    Button { assistant.propose(store: store, onDraft: showDraft) } label: { Label(L("Crear borrador"), systemImage: "wand.and.stars") }
                        .buttonStyle(PrimaryButtonStyle()).disabled(empty || blocked)
                }
            }
        }
        .card(padding: 16)
    }

    private func targetButton(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.callout.weight(selected ? .semibold : .regular))
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.06)))
                .foregroundStyle(selected ? Theme.accent : Color.primary)
        }.buttonStyle(.plain)
    }

    private func providerRow(_ p: AssistantProvider) -> some View {
        let selected = assistant.provider == p
        let ready = assistant.isReady(p)
        return VStack(alignment: .leading, spacing: 10) {
            Button { assistant.provider = p } label: {
                HStack(spacing: 12) {
                    IconBadge(symbol: p.symbol, tint: selected ? Theme.accent : Color.secondary, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title).font(.callout.weight(.semibold))
                        Text(p.how).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if assistant.authBusy == p { PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1) }
                    if assistant.detected { Chip(text: ready ? L("Listo") : L("Sin conectar"), tint: ready ? Theme.good : Color.secondary) }
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Theme.accent : Color.secondary.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if selected { settings(p) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .solidCard(radius: 12, wash: selected ? Theme.accent.opacity(0.08) : .clear)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: selected ? 1.4 : 1))
    }

    @ViewBuilder
    private func settings(_ p: AssistantProvider) -> some View {
        if p.needsKey {
            VStack(alignment: .leading, spacing: 8) {
                if assistant.keySaved.contains(p) {
                    HStack { Label(L("Clave guardada en el Llavero de macOS"), systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary); Spacer()
                        Button(L("Quitar")) { assistant.removeKey(p) }.buttonStyle(SoftButtonStyle(tint: Theme.bad)) }
                } else {
                    HStack(spacing: 6) {
                        SecureField(L("Pega tu clave de API"), text: Binding(get: { assistant.keyDraft[p] ?? "" }, set: { assistant.keyDraft[p] = $0 }))
                            .textFieldStyle(.plain).font(.callout).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                        Button(L("Guardar")) { assistant.saveKey(p) }.buttonStyle(PrimaryButtonStyle()).disabled((assistant.keyDraft[p] ?? "").isEmpty)
                    }
                }
                HStack(spacing: 8) {
                    Text(L("Modelo")).font(.caption).foregroundStyle(.secondary)
                    TextField(p.defaultModel, text: Binding(get: { assistant.models[p] ?? "" }, set: { assistant.models[p] = $0 }))
                        .textFieldStyle(.plain).font(.callout).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                }
            }
        } else if p == .ollama, !assistant.localModels.isEmpty {
            HStack(spacing: 8) {
                Text(L("Modelo")).font(.caption).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { assistant.models[p] ?? "" }, set: { assistant.models[p] = $0 })) {
                    ForEach(assistant.localModels, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer()
            }
        } else if let why = assistant.missing(p) {
            VStack(alignment: .leading, spacing: 8) {
                Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if p.isCommand, assistant.commandPaths[p] != nil { signInButton(p) }
            }
        }
        if p.isCommand, assistant.signedIn[p] == true {
            HStack {
                Label(L("Sesión iniciada"), systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Cerrar sesión")) { Task { await assistant.signOut(p) } }.buttonStyle(SoftButtonStyle(tint: Theme.bad)).disabled(assistant.authBusy != nil)
            }
        }
    }

    /// Opens the provider's own sign-in in the browser; Modo only waits for it to finish
    private func signInButton(_ p: AssistantProvider) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { Task { await assistant.signIn(p) } } label: {
                Label(assistant.authBusy == p ? L("Esperando el navegador…") : L("Iniciar sesión"), systemImage: "person.crop.circle")
            }.buttonStyle(PrimaryButtonStyle()).disabled(assistant.authBusy != nil)
            if let note = assistant.authNote, assistant.authBusy == nil { Text(note).font(.caption).foregroundStyle(Theme.bad) }
        }
    }
}

// MARK: - Modes

private struct ModesPane: View {
    let store: ModoStore
    @State private var dropTarget: String?     // mode over which one is being dragged (to draw the drop mark)

    private var selectedID: String? { store.draft?.defaultID ?? store.draft?.originalID }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 20) {
                list.frame(width: 240)
                Group {
                    if store.draft != nil {
                        ProfileEditor(store: store)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 30)).foregroundStyle(.tertiary)
                            Text(L("Elige un modo para editarlo")).font(.callout).foregroundStyle(.secondary)
                            Text(L("o crea uno nuevo con «Nuevo modo» (arriba a la derecha, o ⌘N).")).font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: 1180)
        .padding(24)
        .frame(maxWidth: .infinity)
        .task { await store.loadServices() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(spacing: 6) { ForEach(store.profiles) { row($0) } }
            }
            if store.profiles.count > 1 {
                Text(L("Arrastra los modos o usa las flechas para ordenarlos."))
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            if store.hasHiddenDefaults {
                Button { Task { await store.recoverFactoryModes() } } label: { Label(L("Recuperar los de fábrica"), systemImage: "arrow.uturn.backward") }
                    .buttonStyle(SoftButtonStyle(fill: true))
            }
            Button { store.revealFolder() } label: { Label(L("Mostrar la carpeta"), systemImage: "folder") }
                .buttonStyle(SoftButtonStyle(fill: true))
        }
    }

    private func row(_ profile: ModoStore.Profile) -> some View {
        let style = ModeStyle.of(profile.id)
        let selected = selectedID == profile.id
        let first = store.profiles.first?.id == profile.id, last = store.profiles.last?.id == profile.id
        let targeted = dropTarget == profile.id
        return HStack(spacing: 4) {
            Button { Task { await store.editProfile(profile) } } label: {
                HStack(spacing: 10) {
                    IconBadge(symbol: style.icon, tint: style.tint, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ModeStyle.pretty(profile.id)).font(.callout.weight(.semibold))
                        Text(store.current == profile.id ? L("Activo") : L("Inactivo"))
                            .font(.caption2).foregroundStyle(store.current == profile.id ? Theme.good : Color.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if store.profiles.count > 1 {
                VStack(spacing: 2) {
                    Button { withAnimation(.snappy(duration: 0.2)) { store.moveProfile(profile.id, by: -1) } } label: { Image(systemName: "chevron.up").frame(width: 20, height: 14) }
                        .disabled(first).help(L("Subir"))
                    Button { withAnimation(.snappy(duration: 0.2)) { store.moveProfile(profile.id, by: 1) } } label: { Image(systemName: "chevron.down").frame(width: 20, height: 14) }
                        .disabled(last).help(L("Bajar"))
                }
                .buttonStyle(.plain).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .solidCard(radius: 10, wash: selected ? Theme.accent.opacity(0.13) : .clear)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1.4))
        .overlay(alignment: .top) { if targeted { Capsule().fill(Theme.accent).frame(height: 3).padding(.horizontal, 6).offset(y: -4) } }
        .draggable(profile.id)
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first else { return false }
            withAnimation(.snappy(duration: 0.2)) { store.moveProfile(id, onto: profile.id) }
            return true
        } isTargeted: { over in
            if over { dropTarget = profile.id } else if dropTarget == profile.id { dropTarget = nil }
        }
        .contextMenu {
            if !profile.custom || profile.modifiesDefault { Button(L("Duplicar como modo nuevo"), systemImage: "plus.square.on.square") { Task { await store.editProfile(profile, duplicate: true) } } }
            Button(L("Editar como texto"), systemImage: "doc.text") { store.edit(profile.id) }
        }
    }
}

// MARK: - Widgets

private struct WidgetsPane: View {
    let stats: StatsStore
    private let settings = AppSettings.shared

    private func tint(_ kind: WidgetKind) -> Color {
        switch kind {
        case .temp: Theme.temp
        case .gpu: Theme.gpu
        case .cpu: Theme.cpu
        case .ram: Theme.ram
        case .disk: Theme.disk
        case .network: Theme.accent
        case .power: Theme.power
        case .claude: Theme.claude
        case .modes: Theme.accent
        }
    }

    var body: some View {
        PaneScroll {
            WidgetBarPreview(stats: stats)
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Widgets · de izquierda a derecha"))
                VStack(spacing: 0) {
                    ForEach(Array(stats.order.enumerated()), id: \.element) { index, kind in
                        if index > 0 { Divider().padding(.leading, 56) }
                        row(kind, index: index)
                    }
                }.card(padding: 6)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Actualización"))
                SettingRow(title: L("Actualizar cada"), detail: L("Más seguido gasta un poco más de batería.")) {
                    Picker("", selection: Binding(get: { settings.statsInterval }, set: { settings.setStatsInterval($0) })) {
                        ForEach([1.0, 2.0, 5.0, 10.0], id: \.self) { Text("\($0 == $0.rounded() ? "\(Int($0))" : "\($0)") s").tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                }.card()
            }
        }
    }

    private func row(_ kind: WidgetKind, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Group { if kind == .modes { ModoLogo(size: 34) } else { IconBadge(symbol: kind.icon, tint: tint(kind), size: 34) } }
                    .opacity(stats.isEnabled(kind) ? 1 : 0.4)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.callout.weight(.semibold))
                    Text(kind.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { stats.move(kind, by: -1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(index == 0).help(L("Mover a la izquierda"))
                Button { stats.move(kind, by: 1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(index == stats.order.count - 1).help(L("Mover a la derecha"))
                Toggle("", isOn: Binding(get: { stats.isEnabled(kind) }, set: { stats.setEnabled(kind, $0) })).labelsHidden().toggleStyle(.switch)
            }
            if kind == .modes && stats.isEnabled(.modes) {
                Toggle(isOn: Binding(get: { settings.showModeName }, set: { settings.setShowModeName($0) })) {
                    Text(L("Mostrar el nombre del modo activo junto al rayo")).font(.caption)
                }.toggleStyle(.checkbox).padding(.leading, 46)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
    }
}

// MARK: - Apariencia

private struct AppearancePane: View {
    let stats: StatsStore
    private let settings = AppSettings.shared

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Tema"))
                SettingRow(title: L("Claro u oscuro"), detail: L("Automático sigue el modo de tu Mac.")) {
                    Picker("", selection: Binding(get: { settings.appearance }, set: { settings.setAppearance($0) })) {
                        ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 240)
                }.card()
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Color de acento"))
                HStack(spacing: 16) {
                    ForEach(AccentChoice.allCases) { choice in
                        let selected = settings.accent == choice
                        Button { settings.setAccent(choice) } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(LinearGradient(colors: [choice.deep, choice.color], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 34, height: 34)
                                    .overlay(Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).opacity(selected ? 1 : 0))
                                    .overlay(Circle().strokeBorder(choice.color.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-4))
                                Text(choice.title).font(.caption).foregroundStyle(selected ? Color.primary : Color.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 4).card()
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(L("Widgets de la barra de menú"))
                WidgetBarPreview(stats: stats, showTitle: false)
                VStack(alignment: .leading, spacing: 14) {
                    SettingRow(title: L("Diseño"), detail: L("Apilado: nombre arriba y valor abajo. Compacto: una sola línea.")) {
                        Picker("", selection: Binding(get: { settings.statsStyle }, set: { settings.setStatsStyle($0) })) {
                            ForEach(StatsStyle.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                    }
                    Divider()
                    SettingRow(title: L("Espacio entre widgets"), detail: L("Más amplio se ve menos apretado en la barra.")) {
                        Picker("", selection: Binding(get: { settings.statsSpacing }, set: { settings.setStatsSpacing($0) })) {
                            ForEach(StatsSpacing.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                    }
                    Divider()
                    SettingRow(title: L("Color de los números"), detail: L("Automático se adapta a la barra. «Según la carga» pasa de verde a ámbar y rojo; «Por dato» da un color a cada widget.")) {
                        Picker("", selection: Binding(get: { settings.statsColor }, set: { settings.setStatsColor($0) })) {
                            ForEach(StatsColor.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.menu).frame(width: 190)
                    }
                    Divider()
                    SettingRow(title: L("Tipografía")) {
                        Picker("", selection: Binding(get: { settings.statsFont }, set: { settings.setStatsFont($0) })) {
                            ForEach(StatsFont.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.menu).frame(width: 190)
                    }
                    Divider()
                    SettingRow(title: L("Tamaño")) {
                        Picker("", selection: Binding(get: { settings.statsSize }, set: { settings.setStatsSize($0) })) {
                            ForEach(StatsSize.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
                    }
                }.card()
                let shown = stats.active.filter { $0 != .modes }
                if !shown.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(L("Color de cada widget"))
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L("Elige un color solo para ese widget. Los demás círculos son colores fijos.")).font(.caption).foregroundStyle(.secondary)
                            ForEach(shown) { kind in
                                HStack(spacing: 12) {
                                    Text(kind.title).font(.callout.weight(.medium)).frame(width: 110, alignment: .leading)
                                    TintPicker(selection: Binding(get: { settings.widgetLook.tint(kind) }, set: { settings.setStatsTint(kind, $0) }))
                                    Spacer(minLength: 0)
                                }
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L("= Como el resto: sigue el ajuste de arriba.")).font(.caption).foregroundStyle(.secondary)
                                Text(L("A Automático: blanco o negro, según la barra de tu Mac.")).font(.caption).foregroundStyle(.secondary)
                            }
                        }.card()
                    }
                }
            }
        }
    }
}

/// Row of colored circles to pick a widget's color
private struct TintPicker: View {
    @Binding var selection: WidgetTint

    var body: some View {
        HStack(spacing: 7) {
            ForEach(WidgetTint.allCases) { tint in
                let selected = selection == tint
                Button { selection = tint } label: {
                    ZStack {
                        switch tint {
                        case .global:
                            Circle().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2]))
                            Text("=").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        case .automatico:
                            Circle().fill(Color.primary.opacity(0.14))
                            Text("A").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.primary)
                        default:
                            Circle().fill(tint.color ?? .clear)
                            if tint == .blanco { Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1) }
                        }
                    }
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2).padding(-3).opacity(selected ? 1 : 0))
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tint.title)
            }
        }
    }
}

/// The menu bar as it ends up with the active widgets (redrawn when the style changes)
private struct WidgetBarPreview: View {
    let stats: StatsStore
    var showTitle = true
    private let settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showTitle { SectionLabel(L("Vista previa de la barra")) }
            ZStack {
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(Color(white: 0.13))
                if stats.active.isEmpty {
                    Text(L("Ningún widget activo")).font(.callout).foregroundStyle(.white.opacity(0.5))
                } else {
                    HStack(spacing: 0) {
                        ForEach(stats.active) { kind in
                            if kind == .modes {
                                ZigzagShape().stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: 14, height: 16).padding(.horizontal, 8)
                            } else {
                                // a template widget is drawn by macOS in the bar's color: on the preview's dark plate that is white
                                WidgetBarView(kind: kind, reading: stats.reading, compact: settings.statsStyle == .compacto, padding: settings.statsSpacing.padding, look: settings.widgetLook,
                                              ink: settings.widgetLook.usesTemplate(kind) ? .white : nil)
                            }
                        }
                    }
                }
            }
            .frame(height: 56)
        }
    }
}

// MARK: - General

private struct PermissionsPane: View {
    let store: ModoStore
    private let model = PermissionsModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Necesarios"))
                PermissionCard(
                    icon: "arrow.triangle.2.circlepath", title: L("Automatización"),
                    why: L("Para cerrar y abrir apps al cambiar de modo."),
                    state: model.automation,
                    primary: model.automation == .granted ? nil : (L("Pedir permiso"), { model.requestAutomation() }),
                    secondary: (L("Abrir ajustes"), { model.openAutomationSettings() }))
                if let place = model.protectedFolder {
                    PermissionCard(
                        icon: "folder", title: L("Carpeta %@", place.name),
                        why: L("Para leer tus modos, que viven en %@.", place.name),
                        state: model.folder,
                        primary: model.folder == .granted ? nil : (L("Abrir ajustes"), { model.openFolderSettings() }),
                        help: L("Actívala en «Archivos y carpetas»."))
                }
                PermissionCard(
                    icon: "internaldrive", title: L("Acceso total al disco"),
                    why: L("Para vaciar la Papelera y limpiar residuos de apps borradas."),
                    state: model.disk,
                    primary: model.disk == .granted ? nil : (L("Abrir ajustes"), { model.openFullDiskSettings() }),
                    secondary: model.disk == .granted ? nil : (L("Mostrar Modo"), { model.revealApp() }),
                    help: L("Pulsa + en el ajuste, elige Modo y actívalo."))
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Opcional"))
                FanAccessCard()
            }
        }
        .onAppear { model.watch(scriptPath: store.scriptPath); model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }
}

/// Fan: enable access once so you don't type the password on every change
private struct FanAccessCard: View {
    private let fans = FanController.shared

    var body: some View {
        let on = fans.passwordless
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: "fan", tint: on ? Theme.good : Color.secondary, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L("Control del ventilador")).font(.callout.weight(.semibold))
                        Chip(text: on ? L("Sin contraseña") : L("Pide contraseña"), tint: on ? Theme.good : Theme.warn)
                    }
                    Text(on ? L("Los botones del ventilador funcionan sin pedir contraseña.")
                            : L("La pides una sola vez y luego ya no."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if on { Button(L("Desactivar")) { fans.disablePasswordless() }.buttonStyle(SoftButtonStyle(tint: Theme.bad)) }
                else { Button(L("Activar sin contraseña")) { fans.enablePasswordless() }.buttonStyle(PrimaryButtonStyle()).fixedSize() }
                if fans.busy { PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1); Text(L("Esperando tu contraseña…")).font(.caption).foregroundStyle(.secondary) }
                Spacer()
            }.disabled(fans.busy)
            if let message = fans.message {
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            if !on {
                Label(L("Instala un ayudante que solo puede mover el ventilador; «Desactivar» lo quita."), systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 14)
        .onAppear { fans.refreshAccess() }
    }
}

private struct PermissionCard: View {
    let icon: String
    let title: String
    let why: String
    let state: PermissionState
    var primary: (String, () -> Void)?
    var secondary: (String, () -> Void)?
    var info: String?
    var help: String?

    private var tint: Color { state == .granted ? Theme.good : state == .missing ? Theme.warn : Color.secondary }
    private var label: String { info ?? (state == .granted ? L("Concedido") : state == .missing ? L("Falta") : L("Sin comprobar")) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: icon, tint: tint, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title).font(.callout.weight(.semibold))
                        Chip(text: label, tint: state == .unknown ? .secondary : tint)
                    }
                    Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if primary != nil || secondary != nil {
                HStack(spacing: 8) {
                    if let primary { Button(primary.0, action: primary.1).buttonStyle(PrimaryButtonStyle()).fixedSize() }
                    if let secondary { Button(secondary.0, action: secondary.1).buttonStyle(SoftButtonStyle()) }
                    Spacer()
                }
            }
            if let help, state != .granted { Label(help, systemImage: "lightbulb.min").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .card(padding: 14)
    }
}

private struct GeneralPane: View {
    let store: ModoStore
    @State private var launch: Bool?

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Arranque"))
                SettingRow(title: L("Abrir Modo al encender el Mac"), detail: L("Así el icono y el monitor ya están en la barra al iniciar sesión.")) {
                    if let launch {
                        Toggle("", isOn: Binding(get: { launch }, set: { setLaunch($0) })).labelsHidden().toggleStyle(.switch)
                    } else {
                        PixelLoader(columns: 4, rows: 3, size: 3, spacing: 1)
                    }
                }.card()
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Archivos"))
                VStack(alignment: .leading, spacing: 14) {
                    SettingRow(title: L("Carpeta de modos"), detail: L("Cada modo es un archivo .zsh que también puedes editar a mano.")) {
                        Button { store.revealFolder() } label: { Label(L("Mostrar"), systemImage: "folder") }.buttonStyle(SoftButtonStyle())
                    }
                    Divider()
                    SettingRow(title: L("Script de Modo"), detail: store.scriptPath) {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: store.scriptPath)]) } label: { Label(L("Mostrar"), systemImage: "doc") }.buttonStyle(SoftButtonStyle())
                    }
                }.card()
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Acerca de"))
                HStack(spacing: 12) {
                    ModoLogo(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modo \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.callout.weight(.semibold))
                        Text(L("Cambia tu Mac de modo: cierra, abre y enciende lo que cada situación necesita.")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { NSApplication.shared.terminate(nil) } label: { Label(L("Salir de Modo"), systemImage: "power") }.buttonStyle(SoftButtonStyle(tint: Theme.bad))
                }.card()
            }
        }
        .task { launch = await autostartOn() }
    }

    private func autostartOn() async -> Bool {
        let result = await runScript(path: store.scriptPath, args: ["autostart", "status"])
        return result.lines.contains { $0.contains(": activado") }
    }

    private func setLaunch(_ on: Bool) {
        launch = on
        Task {
            _ = await runScript(path: store.scriptPath, args: ["autostart", on ? "on" : "off"])
            launch = await autostartOn()
        }
    }
}
