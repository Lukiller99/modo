import Foundation

public struct ScriptResult: Sendable {
    public let status: Int32
    public let lines: [String]
}

/// Runs `/bin/zsh <script> <args…>` and returns its output (without ANSI colors). `onLine` receives each line live.
@MainActor
public func runScript(path: String, args: [String], onLine: (@MainActor (String) -> Void)? = nil) async -> ScriptResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [path] + args
    // A graphical app starts with a minimal PATH: we add Homebrew, etc.
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["MODO_LANG"] = Bundle.main.preferredLocalizations.first ?? "es"   // the engine speaks the app's language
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
    // If some child process keeps the pipe open, we close it so we don't hang.
    try? await Task.sleep(for: .milliseconds(400))
    try? pipe.fileHandleForReading.close()
    return ScriptResult(status: status, lines: await reader.value)
}
