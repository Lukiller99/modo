import Foundation

/// Dónde vive cada cosa.
/// - **Motor** (script `modo`, `lib/`, perfiles por defecto): dentro de Modo.app, solo lectura.
/// - **Datos del usuario** (modos propios, `keep.txt`, estado): `~/Library/Application Support/Modo`.
/// En desarrollo (`swift run`) todo vive junto en `engine/`. `MODO_SCRIPT` y `MODO_HOME` lo sobrescriben.
enum ModoPaths {
    static let script: String = {
        let env = ProcessInfo.processInfo.environment
        if let path = env["MODO_SCRIPT"] { return path }
        if let bundled = Bundle.main.resourceURL?.appending(path: "engine/modo"), FileManager.default.fileExists(atPath: bundled.path) { return bundled.path }
        return FileManager.default.currentDirectoryPath + "/engine/modo"
    }()

    static var engine: URL { URL(fileURLWithPath: script).deletingLastPathComponent() }

    static let data: URL = {
        if let home = ProcessInfo.processInfo.environment["MODO_HOME"] { return URL(fileURLWithPath: home) }
        if script.contains(".app/") {
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Modo")
        }
        return engine
    }()

    /// El script lee MODO_HOME del entorno; lo fijamos una vez para todos los procesos que lance la app.
    static func exportEnvironment() { setenv("MODO_HOME", data.path, 1) }
}
