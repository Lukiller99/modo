import SwiftUI
import UniformTypeIdentifiers

/// Editor of a mode (lives in the Control panel): four groups (General, Apps, Services, Options) and the fixed buttons at the bottom.
struct ProfileEditor: View {
    let store: ModoStore
    @State private var confirmDelete = false
    @State private var confirmRestore = false
    @State private var advancedOpen: Bool?          // nil = opens by itself only if the mode already uses something advanced

    private var hasAdvanced: Bool {
        let x = d.wrappedValue
        return !x.servicesOn.isEmpty || !x.servicesOff.isEmpty || !x.runOnStart.isEmpty || !x.runOnLeave.isEmpty || x.shutdownSims || x.ollama || x.freeOllama
    }
    private var advancedExpanded: Bool { advancedOpen ?? hasAdvanced }

    /// What not everybody needs: folded away unless the mode already uses it
    private var advanced: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { advancedOpen = !advancedExpanded } label: {
                HStack(spacing: 6) {
                    SectionLabel(L("Avanzado"))
                    Image(systemName: advancedExpanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if advancedExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    CommandList(title: L("Al entrar, ejecutar"), text: d.runOnStart)
                    CommandList(title: L("Al salir, ejecutar"), text: d.runOnLeave)
                    Text(L("Se ejecutan uno tras otro, con tu usuario. Úsalos solo si sabes lo que hacen. Ejemplos: «xcrun simctl shutdown all», «launchctl stop ETIQUETA» para apagar un servicio y «launchctl start ETIQUETA» para encenderlo."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.card()
                // Options from earlier versions: no longer edited here (commands are used). If the mode has them, they keep working and can be removed.
                if usesLegacyOptions {
                    HStack(alignment: .center, spacing: 10) {
                        Text(L("Este modo conserva opciones antiguas (%@) que siguen funcionando. Ya no se editan aquí.", legacySummary))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(L("Quitarlas")) { clearLegacyOptions() }.buttonStyle(SoftButtonStyle(tint: Theme.bad))
                    }
                }
            }
        }
    }

    private var legacySummary: String {
        let x = d.wrappedValue
        var parts: [String] = []
        let services = ModoStore.items(x.servicesOn).count + ModoStore.items(x.servicesOff).count
        if services > 0 { parts.append(services == 1 ? L("1 servicio") : L("%@ servicios", services)) }
        if x.shutdownSims { parts.append(L("apagar simuladores de iOS")) }
        if x.ollama || x.freeOllama { parts.append("Ollama") }
        return parts.joined(separator: ", ")
    }

    private func clearLegacyOptions() {
        var x = d.wrappedValue
        x.servicesOn = ""; x.servicesOff = ""; x.shutdownSims = false; x.freeOllama = false; x.ollama = false
        d.wrappedValue = x
    }

    private var usesLegacyOptions: Bool {
        let x = d.wrappedValue
        return x.shutdownSims || x.ollama || x.freeOllama || !x.servicesOn.isEmpty || !x.servicesOff.isEmpty
    }

    private var d: Binding<ModoStore.Draft> { Binding(get: { store.draft ?? ModoStore.Draft() }, set: { store.draft = $0 }) }

    private var title: String {
        let draft = d.wrappedValue
        if let id = draft.defaultID { return L("Editar %@", ModeStyle.pretty(id)) }
        if let id = draft.originalID { return L("Editar %@", ModeStyle.pretty(id)) }
        return L("Modo nuevo")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.bold))
            }
            if let note = d.wrappedValue.note {
                Label { Text(note).font(.callout).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "sparkles").foregroundStyle(Theme.accent) }
                    .frame(maxWidth: .infinity, alignment: .leading).card(padding: 10, highlighted: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    group(L("General")) {
                        field(L("Nombre"), L("p. ej. diseno"), d.id).disabled(d.wrappedValue.defaultID != nil)
                        field(L("Descripción"), L("Para qué sirve este modo"), d.desc)
                        iconPicker(d.icon, tint: ModeStyle.automatic(d.wrappedValue.defaultID ?? d.wrappedValue.id).tint, automatic: ModeStyle.automatic(d.wrappedValue.defaultID ?? d.wrappedValue.id).icon)
                    }
                    group(L("Apps"), note: L("Todo lo demás se cierra, menos Finder y Modo.")) {
                        appField(L("Se quedan abiertas"), d.keep)
                        appField(L("Se abren"), d.open)
                        field(L("Direcciones que se abren"), L("https://… (separadas por comas)"), d.urls)
                    }
                    group(L("Opciones")) {
                        toggle(L("Mantener el Mac despierto"), d.keepAwake)
                        toggle(L("Silenciar el sonido (al salir vuelve como estaba)"), d.muteSound)
                    }
                    advanced
                }
            }
            .frame(maxHeight: .infinity)
            if let error = d.wrappedValue.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.bad)
            }
            HStack(spacing: 8) {
                if d.wrappedValue.originalID != nil && d.wrappedValue.defaultID != nil {
                    Button { confirmRestore = true } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(SoftButtonStyle(tint: Theme.accent))
                        .help(L("Quitar mis cambios y volver al original"))
                        .confirmationDialog(L("Se descartan tus cambios y vuelve el modo original."), isPresented: $confirmRestore) {
                            Button(L("Volver al original"), role: .destructive) { Task { await store.restoreOriginal() } }
                        }
                }
                if d.wrappedValue.originalID != nil || d.wrappedValue.defaultID != nil {
                    Button { confirmDelete = true } label: { Image(systemName: "trash") }
                        .buttonStyle(SoftButtonStyle(tint: Theme.bad))
                        .help(L("Borrar este modo"))
                        .confirmationDialog(d.wrappedValue.defaultID != nil ? L("¿Borrar este modo? Puedes recuperarlo después con «Recuperar los de fábrica».") : L("¿Borrar este modo? No se puede deshacer."), isPresented: $confirmDelete) {
                            Button(L("Borrar el modo"), role: .destructive) { Task { await store.deleteMode() } }
                        }
                }
                Button(L("Descartar")) { store.cancelEditing() }.buttonStyle(SoftButtonStyle(fill: true))
                Button(L("Guardar")) { Task { await store.saveDraft() } }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: - Piezas

    private func group<Content: View>(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            VStack(alignment: .leading, spacing: 10) {
                content()
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }.card()
        }
    }

    /// Grid of icons to pick the mode's icon (the first choice, the automatic one, is what the name gives it)
    private func iconPicker(_ selection: Binding<String?>, tint: Color, automatic: String) -> some View {
        let current = selection.wrappedValue ?? automatic
        let symbols = ([automatic] + ModeIcons.catalog.filter { $0 != automatic })
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Icono")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if selection.wrappedValue != nil {
                    Button(L("Volver al automático")) { selection.wrappedValue = nil }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 40), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(symbols, id: \.self) { symbol in
                    let on = current == symbol
                    Button { selection.wrappedValue = symbol } label: {
                        Image(systemName: symbol).font(.system(size: 15))
                            .frame(width: 36, height: 34)
                            .foregroundStyle(on ? tint : Color.secondary)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? tint.opacity(0.2) : Color.primary.opacity(0.06)))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? tint.opacity(0.7) : Color.clear, lineWidth: 1.3))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title).font(.callout).fixedSize(horizontal: false, vertical: true) }
            .toggleStyle(.switch).controlSize(.small)
    }

    private func input(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text).textFieldStyle(.plain).font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            input(prompt, text)
        }
    }

    /// App names separated by commas, with a button to choose them from /Applications
    private func appField(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                input(L("p. ej. Safari, Notas"), text)
                Button {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    let names = panel.urls.map { $0.deletingPathExtension().lastPathComponent }
                    text.wrappedValue = (ModoStore.items(text.wrappedValue) + names).joined(separator: ", ")
                } label: { Label(L("Elegir"), systemImage: "plus") }
                    .buttonStyle(SoftButtonStyle())
            }
        }
    }
}


/// A mode's Terminal commands: one per row, with an "x" to remove it and a button to add another.
/// Internally they are saved on a single line separated by ";", which is what the engine reads.
private struct CommandList: View {
    let title: String
    @Binding var text: String
    @State private var rows: [Row] = []

    struct Row: Identifiable { let id = UUID(); var text: String }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ForEach($rows) { $row in
                HStack(spacing: 6) {
                    TextField(L("Comando de Terminal"), text: $row.text)
                        .textFieldStyle(.plain).font(.system(.callout, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                    Button { rows.removeAll { $0.id == row.id } } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.07))).contentShape(Circle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L("Quitar este comando"))
                }
            }
            Button { rows.append(Row(text: "")) } label: { Label(L("Añadir comando"), systemImage: "plus") }
                .buttonStyle(SoftButtonStyle())
        }
        .onAppear { load() }
        .onChange(of: rows.map(\.text)) { push() }
        .onChange(of: text) { if ModoStore.joinCommands(rows.map(\.text)) != text { load() } }   // another mode or an assistant draft
    }

    private func load() { rows = ModoStore.commands(text).map { Row(text: $0) } }

    private func push() {
        let joined = ModoStore.joinCommands(rows.map(\.text))
        if joined != text { text = joined }
    }
}
