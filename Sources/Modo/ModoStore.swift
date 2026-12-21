import AppKit
import ModoKit
import Observation

/// State of the menu bar app: `modo` script profiles, current mode, memory and the simulate → confirm → apply step.
@MainActor
@Observable
final class ModoStore {
    struct Profile: Identifiable, Equatable {
        let id: String      // profile name (= the .zsh file's name)
        let desc: String
        let custom: Bool    // false = default (gamemode, codemode); true = created by the user
        var modifiesDefault = false   // true = an edited version of a default profile (same name; "Restore the original" deletes it)
    }

    /// What is edited in a profile. It is saved as `profiles/custom/<name>.zsh`.
    struct Draft: Equatable {
        var originalID: String?        // nil = perfil nuevo
        var defaultID: String?         // if editing a default profile: its name (a version of its own is saved with the same name)
        var id = ""
        var desc = ""
        var keep = ""                  // apps that are not closed (names separated by commas)
        var open = ""                  // apps that are opened
        var urls = ""                  // addresses that are opened
        var servicesOn = ""            // launchd services that are switched on when entering (e.g. the GitHub runner)
        var servicesOff = ""           // launchd services that are switched off when entering
        var keepAwake = true
        var shutdownSims = false
        var muteSound = false          // mute the sound when entering (and give it back as it was when leaving)
        var runOnStart = ""            // Terminal command that runs when entering
        var runOnLeave = ""            // Terminal command that runs when leaving
        var ollama = false             // leave Ollama tuned with a preloaded model
        var ollamaModel = "llama3.2"
        var freeOllama = false         // unload Ollama's models when entering (frees memory)
        var error: String?
        var note: String?              // what the assistant decided (shown above the editor)
        var icon: String?              // icon the user picked (nil = automatic); saved apart, by mode name
    }

    /// A disk cleaning category (regenerated on its own, except the Trash)
    struct CleanItem: Identifiable, Equatable {
        let id: String
        let label: String
        let bytes: Int64
        let permanent: Bool        // Trash: it is deleted forever, so it starts unchecked
        var selected: Bool
    }

    /// Something that takes up space but isn't cache: only reported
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
    private(set) var hasHiddenDefaults = false     // there are deleted factory modes that can be recovered
    private(set) var current: String?
    private(set) var phase: Phase = .idle
    /// Editor de perfiles abierto (nil = cerrado)
    var draft: Draft?
    private(set) var log: [String] = []
    private(set) var memory = MemoryUsage()
    /// Apps that couldn't be closed (they usually have a "save" dialog): forcing them is offered
    private(set) var stubborn = false
    /// Called when a mode was switched (or stopped) without problems, so the menu can close itself.
    /// If something failed or an app stayed open, it is not called: the window stays to show what happened.
    var onSwitched: (() -> Void)?
    /// Disk cleaning (nil = screen closed)
    private(set) var cleanPhase: CleanPhase?
    var cleanItems: [CleanItem] = []
    private(set) var cleanManual: [ManualItem] = []
    private(set) var cleanLog: [String] = []
    /// What else the mode will do according to the simulation (open apps, switch services on/off…), without terminal colors
    private(set) var previewDetails: [String] = []
    /// User services detected (label, active) to choose from in the editor
    private(set) var services: [(label: String, running: Bool)] = []

    let scriptPath = ModoPaths.script
    var root: URL { ModoPaths.data }

    init() { ModoPaths.exportEnvironment() }

    // MARK: - Loading and monitor

    func load() async {
        let result = await runScript(path: scriptPath, args: ["list", "--plain"])
        profiles = Self.sortedBySavedOrder(Self.parseProfiles(result.lines))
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

    // MARK: - Switching mode: simulate → confirm → apply

    /// Simulates first (`--dry-run`) to say which apps would be closed; it touches nothing.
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
        finish(profile, ok: result.status == 0)
    }

    private func finish(_ name: String, ok: Bool) {
        if ok && !stubborn { phase = .idle; log = []; onSwitched?() } else { phase = .finished(name, ok: ok) }
    }

    /// Stops the current mode (tuned Ollama, etc.) and reopens the apps that were closed.
    func stopMode() async {
        phase = .working("detener"); log = []
        let result = await runScript(path: scriptPath, args: ["stop"]) { [weak self] line in self?.log.append(line) }
        readCurrent()
        finish("detener", ok: result.status == 0)
    }

    // MARK: - Disk cleaning (a separate button, not a mode)

    /// Measures what can be deleted (deletes nothing) and shows the list to choose from.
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
        process.arguments = ["-t", file.path]      // in the usual text editor, not Xcode
        try? process.run()
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: customDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([customDirectory])
    }

    // MARK: - Reading the script's output

    /// `modo list --plain`: one line per profile, "name<TAB>description<TAB>default|custom"
    // MARK: - Order of the modes (chosen by the user; saved in UserDefaults)

    private static let orderKey = "modes.order"

    /// Profiles in the order the user chose. New ones (not in the saved list yet) go at the end, in the engine's order.
    static func sortedBySavedOrder(_ all: [Profile]) -> [Profile] {
        let saved = UserDefaults.standard.stringArray(forKey: orderKey) ?? []
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return all.enumerated().sorted { a, b in
            let ra = rank[a.element.id] ?? Int.max, rb = rank[b.element.id] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    private func saveOrder() { UserDefaults.standard.set(profiles.map(\.id), forKey: Self.orderKey) }

    /// One place up (-1) or down (+1).
    func moveProfile(_ id: String, by step: Int) {
        guard let i = profiles.firstIndex(where: { $0.id == id }), profiles.indices.contains(i + step) else { return }
        profiles.swapAt(i, i + step)
        saveOrder()
    }

    /// Drag and drop: the mode takes the place of the one it is dropped on (before it when coming from below, after it when coming from above).
    func moveProfile(_ id: String, onto target: String) {
        guard id != target, let from = profiles.firstIndex(where: { $0.id == id }), let to = profiles.firstIndex(where: { $0.id == target }) else { return }
        profiles.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        saveOrder()
    }

    static func parseProfiles(_ lines: [String]) -> [Profile] {
        let all = lines.compactMap { line -> Profile? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, !parts[0].isEmpty else { return nil }
            return Profile(id: parts[0], desc: L(parts[1]), custom: parts.count >= 3 && parts[2] == "custom")
        }
        // a custom profile with the name of a default one is its edited version: it is shown only once
        let defaults = Set(all.filter { !$0.custom }.map(\.id))
        let overridden = Set(all.filter { $0.custom && defaults.contains($0.id) }.map(\.id))
        return all.compactMap { p in
            if !p.custom && overridden.contains(p.id) { return nil }
            var q = p; q.modifiesDefault = p.custom && overridden.contains(p.id)
            return q
        }
    }

    /// Simulation lines that say what else will happen (without the terminal's color codes)
    static func parseDetails(_ lines: [String]) -> [String] {
        let clean = lines.map { $0.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression) }
        let keys = ["Abriendo:", "URL:", "Apagando servicio:", "Encendiendo servicio:", "Reabriría:", "Apagando simuladores", "Manteniendo el Mac despierto",
                    "Opening:", "Stopping service:", "Starting service:", "Would reopen:", "Shutting down iOS simulators", "Keeping the Mac awake"]   // the engine speaks Spanish or English
        return clean.filter { line in keys.contains { line.hasPrefix($0) } && !line.hasPrefix("Servicio ya") && !line.hasPrefix("Service already") }
    }

    /// In the simulation, the line "Cerrando: Mail, Safari" says which apps would be closed
    static func parseClosing(_ lines: [String]) -> [String] {
        guard let line = lines.first(where: { $0.hasPrefix("Cerrando:") || $0.hasPrefix("Closing:") }) else { return [] }
        return line.drop(while: { $0 != ":" }).dropFirst().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: - Profile editor

    var customDirectory: URL { root.appending(path: "profiles/custom") }

    func loadServices() async {
        let result = await runScript(path: scriptPath, args: ["services", "--plain"])
        services = result.lines.compactMap { line in
            let p = line.split(separator: "\t").map(String.init)
            return p.count == 2 ? (p[0], p[1] == "running") : nil
        }
    }

    func newProfile() { draft = Draft(); Task { await loadServices() } }

    /// Opens the profile in the editor. Default profiles are duplicated as custom ones (so the factory ones don't break).
    func editProfile(_ profile: Profile, duplicate: Bool = false) async {
        let result = await runScript(path: scriptPath, args: ["show", profile.id])
        var fields: [String: String] = [:]
        for line in result.lines { if let eq = line.firstIndex(of: "=") { fields[String(line[..<eq])] = String(line[line.index(after: eq)...]) } }
        if profile.custom && fields["EDITOR"] != "1" { edit(profile.id); return }   // by hand: it opens in the text editor
        let list: (String) -> String = { (fields[$0] ?? "").split(separator: "|").joined(separator: ", ") }
        let editsDefault = (!profile.custom || profile.modifiesDefault) && !duplicate     // the default profile is edited with a version of its own with the same name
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
        d.icon = ModeIcons.shared.overrides[profile.id]     // a duplicate starts with the icon of the original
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
            if let old = d.originalID, old != id { try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(old).zsh")); ModeIcons.shared.remove(old) }
            ModeIcons.shared.set(d.icon, for: id)
            draft = nil
            await load()
        } catch { d.error = L("No pude guardar: %@", error.localizedDescription); draft = d }
    }

    /// Discards your changes to a factory mode: the original comes back
    func restoreOriginal() async {
        guard let d = draft, let old = d.originalID else { draft = nil; return }
        try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(old).zsh"))
        ModeIcons.shared.remove(old)
        draft = nil
        await load()
    }

    /// Deletes the mode being edited, factory or yours. Factory ones are only hidden (they can be recovered).
    func deleteMode() async {
        guard let d = draft else { return }
        if let factory = d.defaultID {
            if let own = d.originalID { try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(own).zsh")) }
            _ = await runScript(path: scriptPath, args: ["hide", factory])
        } else if let own = d.originalID {
            try? FileManager.default.removeItem(at: customDirectory.appending(path: "\(own).zsh"))
        }
        if let gone = d.defaultID ?? d.originalID { ModeIcons.shared.remove(gone) }
        draft = nil
        await load()
    }

    /// Brings back the factory modes you deleted
    func recoverFactoryModes() async {
        _ = await runScript(path: scriptPath, args: ["unhide"])
        await load()
    }

    /// Safe file name: lowercase, digits and hyphens
    static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let mapped = folded.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return mapped.split(separator: "-").joined(separator: "-")
    }

    /// Comma-separated list of names → clean items
    static func items(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// "a; b; c" → ["a", "b", "c"]. A ";" inside quotes doesn't split (e.g. echo "a;b")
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

    /// The reverse: the commands on a single line, which is what the engine reads
    static func joinCommands(_ list: [String]) -> String {
        list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "; ")
    }

    /// zsh text in double quotes (\, ", $ and ` are escaped)
    static func quote(_ text: String) -> String {
        "\"" + text.map { "\\\"$`".contains($0) ? "\\\($0)" : String($0) }.joined() + "\""
    }

    /// The profile file. The first line marks that the app generated it (so it can be reopened in the editor).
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
        // A single on_start and a single on_leave, built from whatever is turned on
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
