import AppKit
import ModoKit
import Observation

/// Estado de la app de barra de menú: perfiles del script `modo`, modo actual, memoria y el paso simular → confirmar → aplicar.
@MainActor
@Observable
final class ModoStore {
    struct Profile: Identifiable, Equatable {
        let id: String      // nombre del perfil (= nombre del archivo .zsh)
        let desc: String
        let custom: Bool    // false = por defecto (gamemode, codemode); true = creado por el usuario
        var modifiesDefault = false   // true = es una versión editada de un perfil por defecto (mismo nombre; «Restaurar el original» la borra)
    }

    /// Lo que se edita de un perfil. Se guarda como `profiles/custom/<nombre>.zsh`.
    struct Draft: Equatable {
        var originalID: String?        // nil = perfil nuevo
        var defaultID: String?         // si edita un perfil por defecto: su nombre (se guarda una versión propia con el mismo nombre)
        var id = ""
        var desc = ""
        var keep = ""                  // apps que no se cierran (nombres separados por comas)
        var open = ""                  // apps que se abren
        var urls = ""                  // direcciones que se abren
        var servicesOn = ""            // servicios de launchd que se encienden al entrar (p. ej. el runner de GitHub)
        var servicesOff = ""           // servicios de launchd que se apagan al entrar
        var keepAwake = true
        var shutdownSims = false
        var muteSound = false          // silenciar el sonido al entrar (y devolverlo como estaba al salir)
        var runOnStart = ""            // comando de Terminal que se ejecuta al entrar
        var runOnLeave = ""            // comando de Terminal que se ejecuta al salir
        var ollama = false             // dejar Ollama afinado con un modelo precargado
        var ollamaModel = "llama3.2"
        var freeOllama = false         // descargar los modelos de Ollama al entrar (libera memoria)
        var error: String?
        var note: String?              // lo que decidió el asistente (se muestra arriba del editor)
    }

    /// Una categoría de la limpieza de disco (se vuelve a generar sola, salvo la Papelera)
    struct CleanItem: Identifiable, Equatable {
        let id: String
        let label: String
        let bytes: Int64
        let permanent: Bool        // Papelera: se borra para siempre, así que empieza sin marcar
        var selected: Bool
    }

    /// Algo que ocupa espacio pero no es caché: solo se informa
    struct ManualItem: Identifiable, Equatable {
        let id = UUID()
        let label: String
        let bytes: Int64
        let hint: String
    }

    enum CleanPhase: Equatable {
        case scanning
        case ready
        case cleaning
        case done(freed: Int64)
    }

    enum Phase: Equatable {
        case idle
        case previewing(String)
        case confirming(String, apps: [String])
        case working(String)
        case finished(String, ok: Bool)
    }

    private(set) var profiles: [Profile] = []
    private(set) var hasHiddenDefaults = false     // hay modos de fábrica borrados que se pueden recuperar
    private(set) var current: String?
    private(set) var phase: Phase = .idle
    /// Editor de perfiles abierto (nil = cerrado)
    var draft: Draft?
    private(set) var log: [String] = []
    private(set) var memory = MemoryUsage()
    /// Apps que no se pudieron cerrar (suelen tener un diálogo de «guardar»): se ofrece forzarlas
    private(set) var stubborn = false
    /// Limpieza de disco (nil = pantalla cerrada)
    private(set) var cleanPhase: CleanPhase?
    var cleanItems: [CleanItem] = []
    private(set) var cleanManual: [ManualItem] = []
    private(set) var cleanLog: [String] = []
    /// Lo que además hará el modo según la simulación (abrir apps, encender/apagar servicios…), ya sin colores de terminal
    private(set) var previewDetails: [String] = []
    /// Servicios de usuario detectados (etiqueta, activo) para elegirlos en el editor
    private(set) var services: [(label: String, running: Bool)] = []

    let scriptPath = ModoPaths.script
    var root: URL { ModoPaths.data }

    init() { ModoPaths.exportEnvironment() }

    // MARK: - Carga y monitor

    func load() async {
        let result = await runScript(path: scriptPath, args: ["list", "--plain"])
        profiles = Self.parseProfiles(result.lines)
        hasHiddenDefaults = !(await runScript(path: scriptPath, args: ["hidden"])).lines.filter { !$0.isEmpty }.isEmpty
        readCurrent()
    }

    func monitor() async {
        while !Task.isCancelled {
            if let usage = readMemoryUsage() { memory = usage }
            if case .working = phase {} else { readCurrent() }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func readCurrent() {
        let value = (try? String(contentsOf: root.appending(path: ".current"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        current = (value?.isEmpty ?? true) ? nil : value
    }

    // MARK: - Cambiar de modo: simular → confirmar → aplicar

    /// Primero simula (`--dry-run`) para decir qué apps se cerrarían; no toca nada.
    func preview(_ profile: String) async {
        guard phase == .idle || { if case .finished = phase { return true } else { return false } }() else { return }
        phase = .previewing(profile); log = []; stubborn = false
        let result = await runScript(path: scriptPath, args: [profile, "--dry-run"])
        if result.status != 0 { log = result.lines; phase = .finished(profile, ok: false); return }
        previewDetails = Self.parseDetails(result.lines)
        phase = .confirming(profile, apps: Self.parseClosing(result.lines))
    }

    func cancel() { phase = .idle; log = [] }

    func confirm(hard: Bool = false) async {
        guard case .confirming(let profile, _) = phase else { return }
        await apply(profile, hard: hard)
    }

    func apply(_ profile: String, hard: Bool) async {
        phase = .working(profile); log = []; stubborn = false
        var args = [profile]; if hard { args.append("--hard") }
        let result = await runScript(path: scriptPath, args: args) { [weak self] line in self?.log.append(line) }
        stubborn = result.lines.contains { $0.contains("Siguen abiertas") || $0.contains("Still open") }
        readCurrent()
        phase = .finished(profile, ok: result.status == 0)
    }

    /// Detiene el modo actual (Ollama afinado, etc.) y reabre las apps que se cerraron.
    func stopMode() async {
        phase = .working("detener"); log = []
        let result = await runScript(path: scriptPath, args: ["stop"]) { [weak self] line in self?.log.append(line) }
        readCurrent()
        phase = .finished("detener", ok: result.status == 0)
    }

    // MARK: - Limpieza de disco (botón aparte, no es un modo)

    /// Mide qué se puede borrar (no borra nada) y enseña la lista para elegir.
    func startCleanAudit() async {
        cleanPhase = .scanning; cleanItems = []; cleanManual = []; cleanLog = []
        let result = await runScript(path: scriptPath, args: ["clean", "--plain"])
        var items: [CleanItem] = []; var manual: [ManualItem] = []
        for line in result.lines {
            let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if p.count >= 4, p[0] == "AUTO" || p[0] == "OPTIN" {
                let bytes = Int64(p[3]) ?? 0
                items.append(CleanItem(id: p[1], label: p[2], bytes: bytes, permanent: p[0] == "OPTIN", selected: p[0] == "AUTO" && bytes > 0))
            } else if p.count >= 4, p[0] == "MANUAL" {
                manual.append(ManualItem(label: p[1], bytes: Int64(p[2]) ?? 0, hint: p[3]))
            }
        }
        cleanItems = items; cleanManual = manual
        cleanPhase = .ready
    }

    var cleanSelectedBytes: Int64 { cleanItems.filter(\.selected).reduce(0) { $0 + $1.bytes } }

    func runClean() async {
        let ids = cleanItems.filter(\.selected).map(\.id)
        guard !ids.isEmpty else { return }
        cleanPhase = .cleaning; cleanLog = []
        var freed: Int64 = 0
        let result = await runScript(path: scriptPath, args: ["clean", "run", ids.joined(separator: ","), "--plain"]) { [weak self] line in
            if !line.hasPrefix("FREED") { self?.cleanLog.append(line) }
        }
        for line in result.lines where line.hasPrefix("FREED\t") { freed = Int64(line.dropFirst(6)) ?? 0 }
        cleanPhase = .done(freed: freed)
    }

    func closeClean() { cleanPhase = nil; cleanItems = []; cleanManual = []; cleanLog = [] }

    // MARK: - Perfiles

    func edit(_ profile: String) {
        let own = ModoPaths.data.appending(path: "profiles/custom/\(profile).zsh")
        let file = FileManager.default.fileExists(atPath: own.path) ? own : ModoPaths.engine.appending(path: "profiles/\(profile).zsh")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-t", file.path]      // en el editor de texto de siempre, no en Xcode
        try? process.run()
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: customDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([customDirectory])
    }

    // MARK: - Lectura de la salida del script

    /// `modo list --plain`: una línea por perfil, «nombre<TAB>descripción<TAB>default|custom»
    static func parseProfiles(_ lines: [String]) -> [Profile] {
        let all = lines.compactMap { line -> Profile? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, !parts[0].isEmpty else { return nil }
            return Profile(id: parts[0], desc: L(parts[1]), custom: parts.count >= 3 && parts[2] == "custom")
        }
        // un perfil propio con el nombre de uno por defecto es su versión editada: se muestra una sola vez
        let defaults = Set(all.filter { !$0.custom }.map(\.id))
        let overridden = Set(all.filter { $0.custom && defaults.contains($0.id) }.map(\.id))
        return all.compactMap { p in
            if !p.custom && overridden.contains(p.id) { return nil }
            var q = p; q.modifiesDefault = p.custom && overridden.contains(p.id)
            return q
        }
    }

    /// Líneas de la simulación que dicen qué más pasará (sin los códigos de color de la terminal)
    static func parseDetails(_ lines: [String]) -> [String] {
        let clean = lines.map { $0.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression) }
        let keys = ["Abriendo:", "URL:", "Apagando servicio:", "Encendiendo servicio:", "Reabriría:", "Apagando simuladores", "Manteniendo el Mac despierto",
                    "Opening:", "Stopping service:", "Starting service:", "Would reopen:", "Shutting down iOS simulators", "Keeping the Mac awake"]   // el motor habla español o inglés
        return clean.filter { line in keys.contains { line.hasPrefix($0) } && !line.hasPrefix("Servicio ya") && !line.hasPrefix("Service already") }
    }

    /// En la simulación, la línea «Cerrando: Mail, Safari» dice qué apps se cerrarían
    static func parseClosing(_ lines: [String]) -> [String] {
        guard let line = lines.first(where: { $0.hasPrefix("Cerrando:") || $0.hasPrefix("Closing:") }) else { return [] }
        return line.drop(while: { $0 != ":" }).dropFirst().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: - Editor de perfiles

    var customDirectory: URL { root.appending(path: "profiles/custom") }

    func loadServices() async {
        let result = await runScript(path: scriptPath, args: ["services", "--plain"])
        services = result.lines.compactMap { line in
            let p = line.split(separator: "\t").map(String.init)
            return p.count == 2 ? (p[0], p[1] == "running") : nil
        }
    }

    func newProfile() { draft = Draft(); Task { await loadServices() } }

    /// Abre el perfil en el editor. Los perfiles por defecto se duplican como personalizados (así no se rompen los de fábrica).
    func editProfile(_ profile: Profile, duplicate: Bool = false) async {
        let result = await runScript(path: scriptPath, args: ["show", profile.id])
        var fields: [String: String] = [:]
        for line in result.lines { if let eq = line.firstIndex(of: "=") { fields[String(line[..<eq])] = String(line[line.index(after: eq)...]) } }
        if profile.custom && fields["EDITOR"] != "1" { edit(profile.id); return }   // a mano: se abre en el editor de texto
        let list: (String) -> String = { (fields[$0] ?? "").split(separator: "|").joined(separator: ", ") }
        let editsDefault = (!profile.custom || profile.modifiesDefault) && !duplicate     // se edita el perfil por defecto con una versión propia del mismo nombre
        var d = Draft(originalID: (profile.custom && !duplicate) ? profile.id : nil, defaultID: editsDefault ? profile.id : nil,
                      id: (profile.custom && !duplicate) || editsDefault ? profile.id : profile.id + "-2", desc: fields["DESC"] ?? "",
                      keep: list("KEEP"), open: list("OPEN"), urls: list("URLS"),
                      servicesOn: list("SERVICES_ON"), servicesOff: list("SERVICES_OFF"),
                      keepAwake: fields["KEEP_AWAKE"] == "1", shutdownSims: fields["SHUTDOWN_SIMS"] != "0")
        if let model = fields["OLLAMA"], !model.isEmpty { d.ollama = true; d.ollamaModel = model }
        d.freeOllama = !(fields["FREEOLLAMA"] ?? "").isEmpty
        d.muteSound = fields["MUTE"] == "1"
        d.runOnStart = fields["RUN_START"] ?? ""
        d.runOnLeave = fields["RUN_LEAVE"] ?? ""
        draft = d
        await loadServices()
    }

    func cancelEditing() { draft = nil }

    func saveDraft() async {
        guard var d = draft else { return }
        let id = d.defaultID ?? Self.slug(d.id)
        if id.isEmpty { d.error = L("Ponle un nombre al perfil (letras y números)."); draft = d; return }
        if id != d.originalID, d.defaultID == nil, profiles.contains(where: { $0.id == id }) { d.error = L("Ya existe un perfil llamado «%@».", id); draft = d; return }
        do {
            try FileManager.default.createDirectory(at: customDirectory, withIntermediateDirectories: true)
            try Self.render(d, id: id).write(to: customDirectory.appending(path: "\(id).zsh"), atomically: true, encoding: .utf8)
            if let old = d.originalID, old != id { try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(old).zsh")) }
            draft = nil
            await load()
        } catch { d.error = L("No pude guardar: %@", error.localizedDescription); draft = d }
    }

    /// Descarta tus cambios de un modo de fábrica: vuelve el original
    func restoreOriginal() async {
        guard let d = draft, let old = d.originalID else { draft = nil; return }
        try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(old).zsh"))
        draft = nil
        await load()
    }

    /// Borra el modo que se está editando, sea de fábrica o tuyo. Los de fábrica solo se ocultan (se pueden recuperar).
    func deleteMode() async {
        guard let d = draft else { return }
        if let factory = d.defaultID {
            if let own = d.originalID { try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(own).zsh")) }
            _ = await runScript(path: scriptPath, args: ["hide", factory])
        } else if let own = d.originalID {
            try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(own).zsh"))
        }
        draft = nil
        await load()
    }

    /// Trae de vuelta los modos de fábrica que borraste
    func recoverFactoryModes() async {
        _ = await runScript(path: scriptPath, args: ["unhide"])
        await load()
    }

    /// Nombre de archivo seguro: minúsculas, números y guiones
    static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let mapped = folded.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return mapped.split(separator: "-").joined(separator: "-")
    }

    /// Lista de nombres separados por comas → elementos limpios
    static func items(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// «a; b; c» → ["a", "b", "c"]. El «;» dentro de comillas no separa (p. ej. echo "a;b")
    static func commands(_ text: String) -> [String] {
        var out: [String] = [], current = "", quote: Character? = nil
        for ch in text.replacingOccurrences(of: "\n", with: ";") {
            if let q = quote { current.append(ch); if ch == q { quote = nil }; continue }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); continue }
            if ch == ";" { out.append(current); current = ""; continue }
            current.append(ch)
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Lo contrario: los comandos en una sola línea, que es lo que lee el motor
    static func joinCommands(_ list: [String]) -> String {
        list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "; ")
    }

    /// Texto zsh entre comillas dobles (se escapan \, ", $ y `)
    static func quote(_ text: String) -> String {
        "\"" + text.map { "\\\"$`".contains($0) ? "\\\($0)" : String($0) }.joined() + "\""
    }

    /// El archivo del perfil. La primera línea marca que lo generó la app (así se puede volver a abrir en el editor).
    static func render(_ d: Draft, id: String) -> String {
        let arr: (String) -> String = { "(" + items($0).map(quote).joined(separator: " ") + ")" }
        var out = """
        # modo:editor — generado por la app de Modo; edítalo desde la app (si lo cambias a mano, la app ya no podrá abrirlo en su editor)
        DESC=\(quote(d.desc.isEmpty ? id : d.desc))
        KEEP=\(arr(d.keep))
        OPEN=\(arr(d.open))
        URLS=\(arr(d.urls))
        SERVICES_ON=\(arr(d.servicesOn))
        SERVICES_OFF=\(arr(d.servicesOff))
        SHUTDOWN_SIMS=\(d.shutdownSims ? 1 : 0)
        KEEP_AWAKE=\(d.keepAwake ? 1 : 0)

        """
        // Un solo on_start y un solo on_leave, armados con lo que haya activado
        var start: [String] = [], leave: [String] = []
        let oneLine: (String) -> String = { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
        let runStart = oneLine(d.runOnStart), runLeave = oneLine(d.runOnLeave)
        if d.muteSound { out += "MODO_MUTE=1\n" }
        if !runStart.isEmpty { out += "MODO_RUN_START=\(quote(runStart))\n" }
        if !runLeave.isEmpty { out += "MODO_RUN_LEAVE=\(quote(runLeave))\n" }
        if d.muteSound {
            start.append("print -r -- \"$(osascript -e 'output muted of (get volume settings)' 2>/dev/null)\" > \"${DATA:-$ROOT}/.muted-before\"; osascript -e 'set volume output muted true' >/dev/null 2>&1")
            leave.append("[[ -f \"${DATA:-$ROOT}/.muted-before\" ]] && { [[ \"$(<\"${DATA:-$ROOT}/.muted-before\")\" == false ]] && osascript -e 'set volume output muted false' >/dev/null 2>&1; rm -f \"${DATA:-$ROOT}/.muted-before\"; }")
        }
        if !runStart.isEmpty { start.append("eval \"$MODO_RUN_START\"") }
        if !runLeave.isEmpty { leave.append("eval \"$MODO_RUN_LEAVE\"") }
        if d.freeOllama && !d.ollama {
            out += "MODO_FREE_OLLAMA=1\n"
            start.append("for m in $(ollama ps 2>/dev/null | awk 'NR>1{print $1}'); do ollama stop \"$m\" >/dev/null 2>&1; done")
        }
        if d.ollama {
            let model = d.ollamaModel.trimmingCharacters(in: .whitespaces).isEmpty ? "llama3.2" : d.ollamaModel.trimmingCharacters(in: .whitespaces)
            out += "MODO_OLLAMA=\(quote(model))\n[[ -f \"$ROOT/lib/ollama.zsh\" ]] && source \"$ROOT/lib/ollama.zsh\"\n"
            start.append("ollama_boost \"$MODO_OLLAMA\" 16384")
            leave.append("ollama_restore \"$MODO_OLLAMA\"")
        }
        if !start.isEmpty { out += "on_start() {\n" + start.map { "  " + $0 }.joined(separator: "\n") + "\n}\n" }
        if !leave.isEmpty { out += "on_leave() {\n" + leave.map { "  " + $0 }.joined(separator: "\n") + "\n}\n" }
        return out
    }
}
