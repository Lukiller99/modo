import SwiftUI
import UniformTypeIdentifiers

/// Editor de un modo (vive en el Panel de control): cuatro grupos (General, Apps, Servicios, Opciones) y los botones fijos abajo.
struct ProfileEditor: View {
    let store: ModoStore
    @State private var confirmDelete = false
    @State private var confirmRestore = false
    @State private var advancedOpen: Bool?          // nil = se abre solo si el modo ya usa algo avanzado

    private var hasAdvanced: Bool {
        let x = d.wrappedValue
        return !x.servicesOn.isEmpty || !x.servicesOff.isEmpty || !x.runOnStart.isEmpty || !x.runOnLeave.isEmpty || x.shutdownSims || x.ollama || x.freeOllama
    }
    private var advancedExpanded: Bool { advancedOpen ?? hasAdvanced }

    /// Lo que no necesita todo el mundo: queda plegado salvo que el modo ya lo use
    private var advanced: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { advancedOpen = !advancedExpanded } label: {
                HStack(spacing: 6) {
                    SectionLabel("Avanzado")
                    Image(systemName: advancedExpanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if advancedExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    field("Al entrar, ejecutar", "Comando de Terminal (opcional)", d.runOnStart)
                    field("Al salir, ejecutar", "Comando de Terminal (opcional)", d.runOnLeave)
                    Text("Se ejecutan con tu usuario. Úsalos solo si sabes lo que hacen. Por ejemplo, «xcrun simctl shutdown all» apaga los simuladores de iOS, «ollama stop llama3.2» libera un modelo y «launchctl stop ETIQUETA» para un servicio.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.card()
                // Opciones de versiones anteriores: solo se ven si este modo ya las usa (ahora se hace con un comando)
                if usesLegacyOptions {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Este modo usa opciones antiguas. Puedes quitarlas y usar un comando en su lugar.").font(.caption).foregroundStyle(.secondary)
                        if !d.wrappedValue.servicesOn.isEmpty || !d.wrappedValue.servicesOff.isEmpty {
                            serviceField("Servicios que se encienden", "p. ej. un servicio de launchd", d.servicesOn)
                            serviceField("Servicios que se apagan (vuelven al salir)", "p. ej. un servicio de launchd", d.servicesOff)
                        }
                        toggle("Apagar los simuladores de iOS", d.shutdownSims)
                        toggle("Descargar los modelos de Ollama (libera memoria)", d.freeOllama).disabled(d.wrappedValue.ollama)
                        toggle("Dejar Ollama (IA local) afinado con un modelo", d.ollama)
                        if d.wrappedValue.ollama { field("Modelo de Ollama", "llama3.2", d.ollamaModel) }
                    }.card()
                }
            }
        }
    }

    private var usesLegacyOptions: Bool {
        let x = d.wrappedValue
        return x.shutdownSims || x.ollama || x.freeOllama || !x.servicesOn.isEmpty || !x.servicesOff.isEmpty
    }

    private var d: Binding<ModoStore.Draft> { Binding(get: { store.draft ?? ModoStore.Draft() }, set: { store.draft = $0 }) }

    private var title: String {
        let draft = d.wrappedValue
        if let id = draft.defaultID { return "Editar \(ModeStyle.pretty(id))" }
        if let id = draft.originalID { return "Editar \(ModeStyle.pretty(id))" }
        return "Modo nuevo"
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
                    group("General") {
                        field("Nombre", "p. ej. diseno", d.id).disabled(d.wrappedValue.defaultID != nil)
                        field("Descripción", "Para qué sirve este modo", d.desc)
                    }
                    group("Apps", note: "Todo lo demás se cierra, menos Finder, Claude y Modo.") {
                        appField("Se quedan abiertas", d.keep)
                        appField("Se abren", d.open)
                        field("Direcciones que se abren", "https://… (separadas por comas)", d.urls)
                    }
                    group("Opciones") {
                        toggle("Mantener el Mac despierto", d.keepAwake)
                        toggle("Silenciar el sonido (al salir vuelve como estaba)", d.muteSound)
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
                        .help("Quitar mis cambios y volver al original")
                        .confirmationDialog("Se descartan tus cambios y vuelve el modo original.", isPresented: $confirmRestore) {
                            Button("Volver al original", role: .destructive) { Task { await store.restoreOriginal() } }
                        }
                }
                if d.wrappedValue.originalID != nil || d.wrappedValue.defaultID != nil {
                    Button { confirmDelete = true } label: { Image(systemName: "trash") }
                        .buttonStyle(SoftButtonStyle(tint: Theme.bad))
                        .help("Borrar este modo")
                        .confirmationDialog(d.wrappedValue.defaultID != nil ? "¿Borrar este modo? Puedes recuperarlo después con «Recuperar los de fábrica»." : "¿Borrar este modo? No se puede deshacer.", isPresented: $confirmDelete) {
                            Button("Borrar el modo", role: .destructive) { Task { await store.deleteMode() } }
                        }
                }
                Button("Descartar") { store.cancelEditing() }.buttonStyle(SoftButtonStyle(fill: true))
                Button("Guardar") { Task { await store.saveDraft() } }.buttonStyle(PrimaryButtonStyle())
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

    /// Servicios de launchd (etiquetas separadas por comas), con un menú para elegirlos de los detectados
    private func serviceField(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                input(prompt, text)
                Menu {
                    ForEach(store.services, id: \.label) { svc in
                        Button("\(svc.running ? "● " : "○ ")\(svc.label)") {
                            let current = ModoStore.items(text.wrappedValue)
                            if !current.contains(svc.label) { text.wrappedValue = (current + [svc.label]).joined(separator: ", ") }
                        }
                    }
                } label: { Label("Elegir", systemImage: "plus") }
                    .menuStyle(.button).buttonStyle(SoftButtonStyle()).fixedSize()
            }
        }
    }

    /// Nombres de apps separados por comas, con un botón para elegirlas de /Applications
    private func appField(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                input("p. ej. Safari, Notas", text)
                Button {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    let names = panel.urls.map { $0.deletingPathExtension().lastPathComponent }
                    text.wrappedValue = (ModoStore.items(text.wrappedValue) + names).joined(separator: ", ")
                } label: { Label("Elegir", systemImage: "plus") }
                    .buttonStyle(SoftButtonStyle())
            }
        }
    }
}
