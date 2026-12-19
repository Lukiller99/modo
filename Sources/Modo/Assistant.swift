import AppKit
import Foundation
import Observation
import Security

// MARK: - Proveedores

/// Where the intelligence that helps you create modes comes from. None is used unless you turn it on.
enum AssistantProvider: String, CaseIterable, Identifiable {
    case claudeCode, codex, anthropicAPI, openAIAPI, ollama
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeCode: L("Claude (suscripción)")
        case .codex: L("ChatGPT (suscripción)")
        case .anthropicAPI: L("Claude (API)")
        case .openAIAPI: L("GPT (API)")
        case .ollama: L("Modelo local")
        }
    }
    var symbol: String {
        switch self {
        case .claudeCode, .anthropicAPI: "sparkle"
        case .codex, .openAIAPI: "bubble.left.and.text.bubble.right"
        case .ollama: "cpu"
        }
    }
    /// One sentence: how it connects
    var how: String {
        switch self {
        case .claudeCode: L("Usa tu suscripción a través del comando «claude». Sin claves.")
        case .codex: L("Usa tu suscripción a través del comando «codex». Sin claves.")
        case .anthropicAPI: L("Con tu clave de API. Se paga por uso.")
        case .openAIAPI: L("Con tu clave de API. Se paga por uso.")
        case .ollama: L("Corre en tu Mac con Ollama. Gratis y privado.")
        }
    }
    var needsKey: Bool { self == .anthropicAPI || self == .openAIAPI }
    var isCommand: Bool { self == .claudeCode || self == .codex }
    var command: String { self == .codex ? "codex" : "claude" }
    var defaultModel: String {
        switch self {
        case .anthropicAPI: "claude-sonnet-5-5"
        case .openAIAPI: "gpt-5-mini"
        default: ""
        }
    }
    /// What leaves your Mac (so it can be told to you plainly)
    var leavesMac: Bool { self != .ollama }
}

// MARK: - Keychain (keys are never saved in text files)

enum Keychain {
    private static let service = "local.modo.assistant"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ account: String, _ value: String) -> Bool {
        delete(account)
        guard !value.isEmpty else { return true }
        let attrs: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                    kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked]
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Assistant state

@MainActor @Observable
final class AssistantStore {
    enum Phase: Equatable { case idle, working, failed(String) }

    var request = ""
    var target: String?                                                  // existing mode being edited (nil = create a new one)
    struct Idea: Identifiable, Equatable { let id = UUID(); let title: String; let prompt: String }
    private(set) var ideas: [Idea] = []
    private(set) var ideasLoading = false
    /// Only for the documentation screenshots: sample ideas (calls no AI)
    func setDemoIdeas(_ list: [(String, String)]) { ideas = list.map { Idea(title: $0.0, prompt: $0.1) } }
    private(set) var phase: Phase = .idle
    private(set) var commandPaths: [AssistantProvider: String] = [:]     // where "claude" or "codex" lives
    private(set) var localModels: [String] = []                          // models installed in Ollama
    private(set) var ollamaRunning = false
    private(set) var detected = false
    private(set) var signedIn: [AssistantProvider: Bool] = [:]               // "claude" / "codex" with an open session (nil = couldn't tell)
    private(set) var authBusy: AssistantProvider?                            // signing in or out right now
    private(set) var authNote: String?                                       // what went wrong, if something did
    var keyDraft: [AssistantProvider: String] = [:]                      // what is being typed (never shown afterwards)
    private(set) var keySaved: Set<AssistantProvider> = []

    var provider: AssistantProvider {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "assistant.provider") }
    }
    var models: [AssistantProvider: String] = [:] {
        didSet { for (p, m) in models { UserDefaults.standard.set(m, forKey: "assistant.model.\(p.rawValue)") } }
    }

    init() {
        provider = AssistantProvider(rawValue: UserDefaults.standard.string(forKey: "assistant.provider") ?? "") ?? .claudeCode
        for p in AssistantProvider.allCases {
            models[p] = UserDefaults.standard.string(forKey: "assistant.model.\(p.rawValue)") ?? p.defaultModel
            if p.needsKey, Keychain.read(p.rawValue) != nil { keySaved.insert(p) }
        }
    }

    /// Is this provider ready to use?
    func isReady(_ p: AssistantProvider) -> Bool {
        switch p {
        case .claudeCode, .codex: commandPaths[p] != nil && signedIn[p] != false      // unknown counts as ready: the command will say if not
        case .anthropicAPI, .openAIAPI: keySaved.contains(p)
        case .ollama: ollamaRunning && !localModels.isEmpty
        }
    }

    /// What this provider is missing, in one sentence
    func missing(_ p: AssistantProvider) -> String? {
        guard detected, !isReady(p) else { return nil }
        if p.isCommand, commandPaths[p] != nil { return L("Todavía no has iniciado sesión en «%@».", p.command) }
        switch p {
        case .claudeCode: return L("No encuentro el comando «claude». Instala Claude Code e inicia sesión.")
        case .codex: return L("No encuentro el comando «codex». Instala Codex CLI e inicia sesión.")
        case .anthropicAPI, .openAIAPI: return L("Pega tu clave de API.")
        case .ollama: return localModels.isEmpty && ollamaRunning ? L("Ollama no tiene modelos. Descarga uno, p. ej. «ollama pull gemma3:12b».") : L("Ollama no está abierto.")
        }
    }

    func saveKey(_ p: AssistantProvider) {
        let key = (keyDraft[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if Keychain.write(p.rawValue, key) { keySaved.insert(p); keyDraft[p] = "" }
    }
    func removeKey(_ p: AssistantProvider) { Keychain.delete(p.rawValue); keySaved.remove(p); keyDraft[p] = "" }

    // MARK: Detection

    func detect() async {
        for p in [AssistantProvider.claudeCode, .codex] {
            if let path = await Self.locate(p.command) { commandPaths[p] = path } else { commandPaths[p] = nil }
        }
        for p in [AssistantProvider.claudeCode, .codex] { signedIn[p] = commandPaths[p] == nil ? nil : await Self.sessionState(p) }
        let tags = await Self.ollamaTags()
        ollamaRunning = tags != nil
        localModels = tags ?? []
        if provider == .ollama, (models[.ollama] ?? "").isEmpty || !localModels.contains(models[.ollama] ?? "") { models[.ollama] = localModels.first ?? "" }
        if models[.ollama] == nil || models[.ollama] == "" { models[.ollama] = localModels.first ?? "" }
        detected = true
    }

    /// Is there an open session? Asks the command itself (it reads nothing of the account except yes/no)
    nonisolated private static func sessionState(_ p: AssistantProvider) async -> Bool? {
        switch p {
        case .claudeCode:
            let out = await runCommand("/bin/zsh", ["-lic", "claude auth status --json 2>/dev/null"])
            guard let data = out.split(separator: "\n").last.map({ Data($0.utf8) }) ?? Optional(Data(out.utf8)),
                  let json = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let logged = json["loggedIn"] as? Bool else { return nil }
            return logged
        case .codex:
            let out = (await runCommand("/bin/zsh", ["-lic", "codex login status 2>&1"])).lowercased()
            if out.contains("not logged in") { return false }
            if out.contains("logged in") { return true }
            return nil
        default: return nil
        }
    }

    /// Opens the browser to sign in with the provider's own command; waits until it finishes (at most 5 minutes)
    func signIn(_ p: AssistantProvider) async {
        guard p.isCommand, authBusy == nil else { return }
        authBusy = p; authNote = nil
        _ = await Self.runWithTimeout("\(p.command) \(p == .codex ? "login" : "auth login --claudeai")", seconds: 300)
        await detect()
        if signedIn[p] != true { authNote = L("No se completó el inicio de sesión.") }
        authBusy = nil
    }

    func signOut(_ p: AssistantProvider) async {
        guard p.isCommand, authBusy == nil else { return }
        authBusy = p; authNote = nil
        _ = await Self.runWithTimeout("\(p.command) \(p == .codex ? "logout" : "auth logout")", seconds: 30)
        await detect()
        authBusy = nil
    }

    /// Runs a command in the user's shell (so it finds `claude` / `codex`) and gives up after `seconds`
    nonisolated private static func runWithTimeout(_ command: String, seconds: Double) async -> String {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lic", command]
            let pipe = Pipe()
            process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return "" }
            let killer = Task { try? await Task.sleep(for: .seconds(seconds)); if process.isRunning { process.terminate() } }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit(); killer.cancel()
            return String(decoding: data, as: UTF8.self)
        }.value
    }

    /// Looks for a command using the user's shell (an app opened from Finder doesn't inherit its PATH)
    nonisolated private static func locate(_ name: String) async -> String? {
        let out = await runCommand("/bin/zsh", ["-lic", "command -v \(name)"])
        let line = out.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
        return line
    }

    nonisolated private static func ollamaTags() async -> [String]? {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = json["models"] as? [[String: Any]] else { return nil }
        return list.compactMap { $0["name"] as? String }.sorted()
    }

    // MARK: Asking for a draft

    /// Asks the chosen provider for a mode and leaves it as a draft in the editor: nothing is saved until you approve it.
    /// With `target` it edits that mode; with `suggest` it reviews the mode and proposes improvements even if you ask for nothing specific.
    func propose(store: ModoStore, suggest: Bool = false, onDraft: @escaping () -> Void) {
        var text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, suggest, target != nil { text = "Revisa este modo y propón mejoras razonables." }
        guard !text.isEmpty, phase != .working else { return }
        phase = .working
        let provider = provider
        let model = models[provider] ?? ""
        let key = provider.needsKey ? Keychain.read(provider.rawValue) : nil
        let path = commandPaths[provider]
        let targetID = target
        let ollamaModels = localModels
        Task {
            do {
                var base: ModoStore.Draft?
                if let id = targetID {
                    guard let profile = store.profiles.first(where: { $0.id == id }) else { throw AssistantError(message: L("Ese modo ya no existe.")) }
                    await store.editProfile(profile)
                    guard let loaded = store.draft else { throw AssistantError(message: L("«%@» está escrito a mano y el asistente no lo puede editar. Cámbialo desde Modos.", ModeStyle.pretty(id))) }
                    base = loaded
                }
                let context = Context.gather(store: store, ollamaModels: ollamaModels, editing: base)
                let raw = try await Self.ask(provider: provider, model: model, key: key, commandPath: path, system: Self.systemPrompt(context, base: base), user: text)
                let draft = try Self.makeDraft(from: raw, context: context, base: base)
                store.draft = draft
                phase = .idle
                onDraft()
            } catch {
                if targetID != nil { store.cancelEditing() }
                phase = .failed((error as? AssistantError)?.message ?? error.localizedDescription)
            }
        }
    }

    /// Three ideas for new modes based on what you have installed; tapping one fills in the request
    func suggestIdeas(store: ModoStore) {
        guard !ideasLoading, phase != .working else { return }
        ideasLoading = true
        let provider = provider
        let model = models[provider] ?? ""
        let key = provider.needsKey ? Keychain.read(provider.rawValue) : nil
        let path = commandPaths[provider]
        let context = Context.gather(store: store, ollamaModels: localModels, editing: nil)
        Task {
            defer { ideasLoading = false }
            do {
                let raw = try await Self.ask(provider: provider, model: model, key: key, commandPath: path, system: Self.ideasPrompt(context), user: "Dame tres ideas.")
                ideas = try Self.parseIdeas(raw)
                phase = .idle
            } catch { phase = .failed((error as? AssistantError)?.message ?? error.localizedDescription) }
        }
    }

    // MARK: Context given to the model (only app and service names; nothing personal)

    struct Context {
        var apps: [String]
        var services: [String]
        var existingModes: [String]
        var ollamaModels: [String]

        var extraApps: Set<String> = []        // apps the edited mode already had (kept even if they aren't installed)
        var extraServices: Set<String> = []

        @MainActor static func gather(store: ModoStore, ollamaModels: [String], editing: ModoStore.Draft?) -> Context {
            var apps = Set<String>()
            for dir in ["/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".app") {
                    apps.insert(String(name.dropLast(4)))
                }
            }
            var c = Context(apps: apps.sorted(), services: store.services.map(\.label), existingModes: store.profiles.map(\.id), ollamaModels: ollamaModels)
            if let d = editing {
                c.existingModes.removeAll { $0 == (d.defaultID ?? d.originalID ?? d.id) }
                c.extraApps = Set(ModoStore.items(d.keep) + ModoStore.items(d.open))
                c.extraServices = Set(ModoStore.items(d.servicesOn) + ModoStore.items(d.servicesOff))
            }
            return c
        }
    }

    @MainActor static func describe(_ d: ModoStore.Draft) -> String {
        let object: [String: Any] = ["name": d.id, "description": d.desc, "keep": ModoStore.items(d.keep), "open": ModoStore.items(d.open), "urls": ModoStore.items(d.urls),
                                     "keepAwake": d.keepAwake, "muteSound": d.muteSound, "runOnStart": d.runOnStart, "runOnLeave": d.runOnLeave]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated static func ideasPrompt(_ c: Context) -> String {
        """
        Eres el asistente de Modo, una app de macOS que cambia el Mac entre «modos»: al activar uno se cierran las apps que no hacen falta y se abren las que sí.
        Propón TRES ideas de modos nuevos que tengan sentido con las apps instaladas y que no se parezcan a los que ya existen.
        Escribe «title» y «prompt» en \(Lang.name).
        Responde SOLO con JSON válido, sin texto extra: {"ideas": [{"title": "2 a 4 palabras", "prompt": "la petición, en primera persona y en una frase, que la persona enviaría para crear ese modo"}]}
        Apps instaladas: \(c.apps.joined(separator: ", ")).
        Modos que ya existen: \(c.existingModes.joined(separator: ", ")).
        No inventes apps.
        """
    }

    nonisolated static func parseIdeas(_ raw: String) throws -> [Idea] {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(raw[start...end].utf8)) as? [String: Any], let list = object["ideas"] as? [[String: Any]]
        else { throw AssistantError(message: L("No entendí las ideas del modelo. Prueba otra vez.")) }
        let ideas = list.compactMap { i -> Idea? in
            guard let t = i["title"] as? String, let p = i["prompt"] as? String, !t.isEmpty, !p.isEmpty else { return nil }
            return Idea(title: t, prompt: p)
        }
        guard !ideas.isEmpty else { throw AssistantError(message: L("El modelo no propuso ideas. Prueba otra vez.")) }
        return Array(ideas.prefix(3))
    }

    @MainActor static func systemPrompt(_ c: Context, base: ModoStore.Draft?) -> String {
        let editing = base.map {
            """

            Estás EDITANDO un modo que ya existe. Su configuración actual es:
            \(describe($0))
            Devuelve el modo COMPLETO ya modificado: conserva todo lo que la persona no pidió cambiar (incluido el nombre «\($0.id)»). \
            Si la petición es revisar o mejorar, haz solo mejoras claras y explícalas en «note» (qué cambiaste y por qué, en una o dos frases).
            """
        } ?? ""
        return """
        Eres el asistente de Modo, una app de macOS que cambia el Mac entre «modos»: al activar uno se cierran las apps que no hacen falta, \
        se abren las que sí. Tu trabajo: convertir lo que pide la persona en UN modo.
        Responde SOLO con un objeto JSON válido, sin texto antes ni después ni bloques de código, con estas claves:
        {"name": "palabra en minúsculas, sin espacios ni acentos (máx. 20 letras)",
         "description": "una frase corta en español",
         "keep": ["apps que se quedan abiertas"],
         "open": ["apps que se abren al entrar"],
         "urls": ["https://… direcciones que se abren"],
         "keepAwake": true o false,
         "muteSound": true o false (silenciar el sonido mientras dura el modo),
         "runOnStart": "comando de Terminal que se ejecuta al entrar, o \"\" si no hace falta",
         "runOnLeave": "comando de Terminal que se ejecuta al salir, o \"\" si no hace falta",
         "note": "una frase opcional para la persona: qué decidiste y por qué"}
        Reglas:
        - Todo lo que no esté en «keep» se cierra. Sé conservador: mejor dejar una app de más que cerrar algo útil.
        - Usa SOLO apps de esta lista, con el nombre exacto: \(c.apps.joined(separator: ", ")).
        - Los comandos de Terminal («runOnStart» al entrar, «runOnLeave» al salir) son OPCIONALES: ponlos solo si la persona los pide o si hacen falta para lo que pide. \
        Deben ser UNA sola línea de zsh; para varios comandos, sepáralos con «;». Que sean cortos, seguros y reversibles (lo que se enciende al entrar, se apaga al salir).
        - Para arrancar o parar un servicio usa «launchctl start ETIQUETA» y «launchctl stop ETIQUETA» con una etiqueta EXACTA de esta lista: \(c.services.isEmpty ? "(no hay servicios)" : c.services.joined(separator: ", ")). Nunca uses «sudo».
        - Prohibido en los comandos: sudo, rm -r / rm -f, descargar y ejecutar (curl, wget), formatear o borrar discos, apagar o reiniciar el Mac. Se descartarán.
        - Escribe «description», «note» y cualquier texto dirigido a la persona en \(Lang.name).
        - Finder y Modo siempre se quedan abiertos; no hace falta ponerlos. TODO lo demás se cierra, también Claude (la app): ponla en «keep» solo si la persona trabaja en ella y no quiere que se cierre.
        - Estos nombres ya existen, elige otro: \(c.existingModes.joined(separator: ", ")).
        - No inventes apps, servicios ni direcciones. Los comandos los revisa la persona antes de guardar.\(editing)
        """
    }

    // MARK: Llamadas

    struct AssistantError: Error { let message: String }

    nonisolated static func ask(provider: AssistantProvider, model: String, key: String?, commandPath: String?, system: String, user: String) async throws -> String {
        switch provider {
        case .claudeCode:
            guard let path = commandPath else { throw AssistantError(message: L("No encuentro el comando «claude».")) }
            // No tools: it only answers with text; it can't touch files or run anything
            var args = ["-p", "--tools", "", "--no-session-persistence", "--system-prompt", system]
            if !model.isEmpty { args += ["--model", model] }
            args.append(user)
            return try await runProcess(path, args, timeout: 150)
        case .codex:
            guard let path = commandPath else { throw AssistantError(message: L("No encuentro el comando «codex».")) }
            return try await runProcess(path, ["exec", "--skip-git-repo-check", "--sandbox", "read-only", system + "\n\nPetición de la persona:\n" + user], timeout: 180)
        case .anthropicAPI:
            guard let key, !key.isEmpty else { throw AssistantError(message: L("Falta la clave de API de Claude.")) }
            let body: [String: Any] = ["model": model, "max_tokens": 1500, "system": system, "messages": [["role": "user", "content": user]]]
            let json = try await post("https://api.anthropic.com/v1/messages", headers: ["x-api-key": key, "anthropic-version": "2023-06-01"], body: body)
            if let content = json["content"] as? [[String: Any]], let text = content.compactMap({ $0["text"] as? String }).first { return text }
            throw AssistantError(message: errorText(json) ?? L("Claude no devolvió texto."))
        case .openAIAPI:
            guard let key, !key.isEmpty else { throw AssistantError(message: L("Falta la clave de API de OpenAI.")) }
            let body: [String: Any] = ["model": model, "response_format": ["type": "json_object"],
                                       "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            let json = try await post("https://api.openai.com/v1/chat/completions", headers: ["Authorization": "Bearer \(key)"], body: body)
            if let choices = json["choices"] as? [[String: Any]], let msg = choices.first?["message"] as? [String: Any], let text = msg["content"] as? String { return text }
            throw AssistantError(message: errorText(json) ?? L("GPT no devolvió texto."))
        case .ollama:
            guard !model.isEmpty else { throw AssistantError(message: L("Elige un modelo de Ollama.")) }
            let body: [String: Any] = ["model": model, "stream": false, "format": "json", "options": ["temperature": 0.2],
                                       "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            let json = try await post("http://127.0.0.1:11434/api/chat", headers: [:], body: body, timeout: 300)
            if let msg = json["message"] as? [String: Any], let text = msg["content"] as? String { return text }
            throw AssistantError(message: errorText(json) ?? L("El modelo local no devolvió texto."))
        }
    }

    nonisolated private static func errorText(_ json: [String: Any]) -> String? {
        if let e = json["error"] as? [String: Any], let m = e["message"] as? String { return m }
        return json["error"] as? String
    }

    nonisolated private static func post(_ url: String, headers: [String: String], body: [String: Any], timeout: TimeInterval = 90) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw AssistantError(message: L("Dirección no válida.")) }
        var req = URLRequest(url: u); req.httpMethod = "POST"; req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AssistantError(message: L("Respuesta que no entiendo.")) }
        return json
    }

    /// Runs a command and returns its output; it is cut off if it takes too long
    nonisolated private static func runProcess(_ path: String, _ args: [String], timeout: TimeInterval) async throws -> String {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = (env["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin:" + (URL(fileURLWithPath: path).deletingLastPathComponent().path)
            process.environment = env
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            let out = Pipe(), err = Pipe()
            process.standardOutput = out; process.standardError = err; process.standardInput = FileHandle.nullDevice
            try process.run()
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer.cancel()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if process.terminationStatus != 0 || text.isEmpty {
                let why = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw AssistantError(message: why.isEmpty ? L("El comando terminó sin respuesta (¿has iniciado sesión?).") : String(why.prefix(240)))
            }
            return text
        }.value
    }

    /// Why a command proposed by the model is not accepted (nil if it passes the filter). Not a guarantee: it's a basic safety net
    nonisolated static func unsafeReason(_ command: String) -> String? {
        if command.count > 300 { return L("demasiado largo") }
        let rules: [(String, String)] = [
            (#"\bsudo\b"#, L("usa sudo")),
            (#"\brm\s+-[A-Za-z]*[rRfF]"#, L("borra archivos con rm -r / -f")),
            (#"\b(curl|wget)\b"#, L("descarga de internet")),
            (#"\|\s*(sudo\s+)?(ba|z|da)?sh\b"#, L("ejecuta lo que recibe por tubería")),
            (#"\b(mkfs|fdisk)\b|\bdiskutil\s+(erase|reformat|partition|secure)"#, L("toca los discos")),
            (#"\bdd\s+if="#, L("usa dd")),
            (#"\b(reboot|halt)\b|(^|[;&|]\s*)shutdown\b"#, L("apaga o reinicia el Mac")),
            (#">\s*/dev/(?!null\b)|\bchmod\s+-R|\bchown\b"#, L("cambia permisos o dispositivos")),     // /dev/null is harmless: it is how background commands drop their output
            (#"\.(zshrc|zprofile|bashrc|bash_profile)\b"#, L("toca archivos de arranque del shell")),
        ]
        for (pattern, why) in rules where command.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return why }
        return nil
    }

    // MARK: From the answer to the draft (with validation: the model can be wrong)

    @MainActor
    static func makeDraft(from raw: String, context: Context, base: ModoStore.Draft?) throws -> ModoStore.Draft {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(raw[start...end].utf8)) as? [String: Any]
        else { throw AssistantError(message: L("No entendí la respuesta del modelo. Prueba otra vez o con otro proveedor.")) }

        let b = base ?? ModoStore.Draft()
        func list(_ key: String, _ fallback: String) -> [String] {
            guard let values = object[key] as? [String] else { return ModoStore.items(fallback) }
            return values.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { object[key] as? Bool ?? fallback }

        var notes: [String] = []
        let installed = Dictionary(uniqueKeysWithValues: context.apps.map { ($0.lowercased(), $0) })
        let already = Dictionary(uniqueKeysWithValues: context.extraApps.map { ($0.lowercased(), $0) })
        let protected: Set<String> = ["finder", "modo"]
        func apps(_ key: String, _ fallback: String) -> [String] {
            var out: [String] = []
            for name in list(key, fallback) where !protected.contains(name.lowercased()) {
                if let real = installed[name.lowercased()] ?? already[name.lowercased()] { if !out.contains(real) { out.append(real) } }
                else { notes.append(L("«%@» no está instalada y la quité.", name)) }
            }
            return out
        }
        var d = b
        if base == nil {
            var name = ModoStore.slug((object["name"] as? String) ?? "")
            if name.isEmpty { name = "nuevo" }
            if context.existingModes.contains(name) {
                var n = 2; while context.existingModes.contains("\(name)\(n)") { n += 1 }
                name = "\(name)\(n)"
            }
            d.id = String(name.prefix(24))
        }
        d.desc = (object["description"] as? String) ?? b.desc
        d.keep = apps("keep", b.keep).joined(separator: ", ")
        d.open = apps("open", b.open).joined(separator: ", ")
        d.urls = list("urls", b.urls).filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") }.joined(separator: ", ")
        d.keepAwake = flag("keepAwake", b.keepAwake)
        d.muteSound = flag("muteSound", b.muteSound)
        // Terminal commands: the model proposes them, but dangerous ones are cleaned up and discarded; the person reviews them before saving
        var proposed = false
        func command(_ key: String, _ fallback: String) -> String {
            guard let raw = object[key] as? String else { return fallback }
            let line = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { return "" }
            if let why = unsafeReason(line) { notes.append(L("Quité un comando (%@): %@…", why, line.prefix(60))); return fallback }
            // "launchctl start/stop LABEL": the label has to actually exist
            let known = Set(context.services).union(context.extraServices)
            if let regex = try? NSRegularExpression(pattern: #"launchctl\s+(?:start|stop)\s+([^\s;&|]+)"#) {
                for m in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    if let r = Range(m.range(at: 1), in: line), !known.contains(String(line[r])) {
                        notes.append(L("Quité un comando: el servicio «%@» no existe.", line[r])); return fallback
                    }
                }
            }
            if line != fallback { proposed = true }
            return line
        }
        d.runOnStart = command("runOnStart", b.runOnStart)
        d.runOnLeave = command("runOnLeave", b.runOnLeave)
        if proposed { notes.append(L("Escribí comandos de Terminal en «Avanzado»: léelos antes de guardar, se ejecutan con tu usuario.")) }
        // Services, simulators and Ollama are not touched by the assistant: they are kept as they were
        d.error = nil
        if let note = object["note"] as? String, !note.isEmpty { notes.insert(note, at: 0) }
        d.note = notes.isEmpty ? nil : notes.joined(separator: " ")
        return d
    }
}
