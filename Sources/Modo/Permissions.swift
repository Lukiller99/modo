import AppKit
import Carbon.OpenScripting
import Foundation
import Observation

enum PermissionState { case granted, missing, unknown }

/// Qué permisos de macOS necesita Modo, para qué, y si ya los tiene.
/// macOS no deja darlos por la app: solo se pueden pedir (Automatización) o abrir el ajuste donde el usuario los activa.
@MainActor
@Observable
final class PermissionsModel {
    static let shared = PermissionsModel()
    private(set) var disk: PermissionState = .unknown
    private(set) var automation: PermissionState = .unknown
    private(set) var folder: PermissionState = .unknown
    /// Carpeta protegida donde vive el kit de Modo (Escritorio, Documentos o Descargas), si es el caso
    private(set) var protectedFolder: (name: String, path: String)?

    var allGranted: Bool { disk == .granted && automation == .granted && (protectedFolder == nil || folder == .granted) }

    /// Dónde está el script de Modo: si cuelga de una carpeta que macOS protege, hay que darle acceso
    func watch(scriptPath: String) {
        let home = NSHomeDirectory()
        for (name, dir) in [(L("Escritorio"), "Desktop"), (L("Documentos"), "Documents"), (L("Descargas"), "Downloads")] where scriptPath.hasPrefix("\(home)/\(dir)/") {
            protectedFolder = (name, "\(home)/\(dir)")
        }
    }

    func refresh() {
        disk = Self.checkDisk()
        Task {
            let status = await Task.detached { Self.automationStatus(ask: false) }.value
            automation = Self.state(of: status)
        }
        if let path = protectedFolder?.path {
            Task { folder = await Task.detached { Self.checkFolder(path) }.value }
        }
    }

    /// Muestra el aviso de macOS («Modo quiere controlar System Events»)
    func requestAutomation() {
        Task {
            let status = await Task.detached { Self.automationStatus(ask: true) }.value
            automation = Self.state(of: status)
        }
    }

    // MARK: Comprobaciones

    /// Acceso total al disco: sin él macOS esconde la Papelera y las carpetas protegidas de ~/Library
    nonisolated private static func checkDisk() -> PermissionState {
        let path = NSHomeDirectory() + "/.Trash"
        guard let dir = opendir(path) else { return errno == EPERM || errno == EACCES ? .missing : .unknown }
        closedir(dir)
        return .granted
    }

    /// Carpeta protegida (Escritorio…). Ojo: si macOS aún no preguntó, abrirla hace que pregunte, por eso va fuera del hilo principal
    nonisolated private static func checkFolder(_ path: String) -> PermissionState {
        guard let dir = opendir(path) else { return errno == EPERM || errno == EACCES ? .missing : .unknown }
        closedir(dir)
        return .granted
    }

    /// Automatización de System Events (con él Modo sabe qué apps hay abiertas y las cierra)
    nonisolated private static func automationStatus(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    nonisolated private static func state(of status: OSStatus) -> PermissionState {
        switch status {
        case noErr: .granted
        case OSStatus(errAEEventNotPermitted), OSStatus(errAEEventWouldRequireUserConsent): .missing
        default: .unknown         // p. ej. System Events todavía no está abierto
        }
    }

    // MARK: Acciones

    func openFullDiskSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") }
    func openFolderSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") }
    func openAutomationSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
    func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    private func open(_ url: String) { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }

    /// La primera vez que se abre la app: pide lo que falta y enseña la pantalla de permisos (una sola vez)
    func onboardIfNeeded(show: @escaping () -> Void) {
        let key = "permissions.onboarded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            refresh()
            try? await Task.sleep(for: .seconds(1))
            guard !allGranted else { UserDefaults.standard.set(true, forKey: key); return }
            UserDefaults.standard.set(true, forKey: key)
            show()
            if automation != .granted { requestAutomation() }
        }
    }
}
