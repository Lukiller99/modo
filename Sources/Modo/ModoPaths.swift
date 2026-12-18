import Foundation

/// Where everything lives.
/// - **Engine** (`modo` script, `lib/`, default profiles): inside Modo.app, read-only.
/// - **User data** (own modes, `keep.txt`, state): `~/Library/Application Support/Modo`.
/// In development (`swift run`) everything lives together in `engine/`. `MODO_SCRIPT` and `MODO_HOME` override it.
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

    /// The script reads MODO_HOME from the environment; we set it once for every process the app launches.
    static func exportEnvironment() { setenv("MODO_HOME", data.path, 1) }
}
