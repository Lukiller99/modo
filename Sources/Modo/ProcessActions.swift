import AppKit
import Darwin
import SwiftUI

/// Qué se puede hacer con una fila de la lista de procesos: cerrar la app dueña (lo normal) o el proceso suelto, siempre con protecciones.
struct ProcessTarget: Equatable {
    var label: String              // «Cerrar Microsoft Edge»
    var detail: String             // una frase de ayuda
    var blockedReason: String?     // si no se puede cerrar, por qué
    var appPID: pid_t?             // la app dueña (se cierra ella entera, no un trozo)
    var pids: [pid_t]
    var canClose: Bool { blockedReason == nil }
}

enum ProcessKiller {
    /// Nombres que nunca se tocan: sin ellos el Mac o esta sesión dejan de funcionar
    private static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "windowserver", "loginwindow", "finder", "dock", "systemuiserver", "controlcenter", "notificationcenter",
        "claude", "modo", "spotlight", "coreaudiod", "bluetoothd", "airportd", "sshd", "tailscaled",
    ]

    /// Ruta del ejecutable de un proceso
    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// La .app más externa que contiene a ese ejecutable (los «Helper» viven dentro de la app principal)
    private static func appBundlePath(_ executable: String) -> String? {
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.upperBound].dropLast())
    }

    @MainActor
    static func resolve(_ row: ProcessRow) -> ProcessTarget {
        let me = getpid()
        let pids = row.pids.filter { $0 != me }
        func blocked(_ why: String) -> ProcessTarget { ProcessTarget(label: L("No se puede cerrar"), detail: why, blockedReason: why, appPID: nil, pids: pids) }

        guard let first = pids.first else { return blocked(L("Ya no está abierto.")) }
        if protectedNames.contains(row.name.lowercased()) { return blocked(L("Es parte de macOS o de esta sesión; Modo no lo toca.")) }
        if row.uid != getuid() { return blocked(L("Es un proceso del sistema, no tuyo.")) }

        let exe = path(of: first) ?? ""
        if let bundle = appBundlePath(exe),
           let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == bundle && $0.activationPolicy != .prohibited }) {
            let name = app.localizedName ?? URL(fileURLWithPath: bundle).deletingPathExtension().lastPathComponent
            if protectedNames.contains(name.lowercased()) || app.bundleIdentifier == "local.modo" || app.bundleIdentifier == "com.apple.finder" {
                return blocked(L("«%@» no se puede cerrar desde aquí.", name))
            }
            return ProcessTarget(label: L("Cerrar %@", name), detail: L("Cierra la app entera. Si tiene algo sin guardar, te preguntará."), blockedReason: nil, appPID: app.processIdentifier, pids: pids)
        }
        if exe.hasPrefix("/System/") || exe.hasPrefix("/usr/") || exe.hasPrefix("/bin/") || exe.hasPrefix("/sbin/") {
            return blocked(L("Es un proceso de macOS."))
        }
        return ProcessTarget(label: L("Cerrar %@", row.name), detail: pids.count > 1 ? L("Cierra los %@ procesos con este nombre.", pids.count) : L("Cierra este proceso."), blockedReason: nil, appPID: nil, pids: pids)
    }

    /// Cierra con calma (la app puede preguntar si hay algo sin guardar) o, con `force`, al instante.
    @MainActor
    static func close(_ target: ProcessTarget, force: Bool) {
        guard target.canClose else { return }
        if let pid = target.appPID, let app = NSRunningApplication(processIdentifier: pid) {
            _ = force ? app.forceTerminate() : app.terminate()
        } else {
            for pid in target.pids where pid > 1 { kill(pid, force ? SIGKILL : SIGTERM) }
        }
    }

    /// ¿Sigue vivo algo de este objetivo?
    @MainActor
    static func isAlive(_ target: ProcessTarget) -> Bool {
        if let pid = target.appPID { return NSRunningApplication(processIdentifier: pid)?.isTerminated == false }
        return target.pids.contains { kill($0, 0) == 0 }
    }
}
