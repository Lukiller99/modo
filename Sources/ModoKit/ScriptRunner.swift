import Foundation

public struct ScriptResult: Sendable {
    public let status: Int32
    public let lines: [String]
}

/// Ejecuta `/bin/zsh <script> <args…>` y devuelve su salida (sin colores ANSI). `onLine` recibe cada línea en vivo.
@MainActor
public func runScript(path: String, args: [String], onLine: (@MainActor (String) -> Void)? = nil) async -> ScriptResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [path] + args
    // Una app gráfica arranca con un PATH mínimo: añadimos Homebrew, etc.
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["MODO_LANG"] = Bundle.main.preferredLocalizations.first ?? "es"   // el motor habla en el idioma de la app
    process.environment = env
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe

    let reader = Task { @MainActor () -> [String] in
        var collected: [String] = []
        do {
            for try await raw in pipe.fileHandleForReading.bytes.lines {
                let line = raw.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
                collected.append(line)
                onLine?(line)
            }
        } catch {}
        return collected
    }

    let status: Int32 = await withCheckedContinuation { continuation in
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch {
            onLine?("No pude ejecutar el script: \(error.localizedDescription)")
            continuation.resume(returning: -1)
        }
    }
    // Si algún proceso hijo mantiene la tubería abierta, la cerramos para no quedarnos colgados.
    try? await Task.sleep(for: .milliseconds(400))
    try? pipe.fileHandleForReading.close()
    return ScriptResult(status: status, lines: await reader.value)
}
