import AppKit
import Carbon.OpenScripting
import Foundation
import Observation

enum PermissionState { case granted, missing, unknown }

/// Which macOS permissions Modo needs, what for, and whether it already has them.
/// macOS doesn't let the app grant them: they can only be requested (Automation) or the setting opened where the user turns them on.
@MainActor
@Observable
final class PermissionsModel {
    static let shared = PermissionsModel()
    private(set) var disk: PermissionState = .unknown
    private(set) var automation: PermissionState = .unknown
    private(set) var folder: PermissionState = .unknown
    /// Protected folder where the Modo kit lives (Desktop, Documents or Downloads), if that is the case
    private(set) var protectedFolder: (name: String, path: String)?

    var allGranted: Bool { disk == .granted && automation == .granted && (protectedFolder == nil || folder == .granted) }

    /// Where the Modo script is: if it hangs from a folder macOS protects, it has to be given access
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

    /// Shows the macOS prompt ("Modo wants to control System Events")
    func requestAutomation() {
        Task {
            let status = await Task.detached { Self.automationStatus(ask: true) }.value
            automation = Self.state(of: status)
        }
    }

    // MARK: Comprobaciones

    /// Full Disk Access: without it macOS hides the Trash and the protected folders of ~/Library
    nonisolated private static func checkDisk() -> PermissionState {
        let path = NSHomeDirectory() + "/.Trash"
        guard let dir = opendir(path) else { return errno == EPERM || errno == EACCES ? .missing : .unknown }
        closedir(dir)
        return .granted
    }

    /// Protected folder (Desktop…). Careful: if macOS hasn't asked yet, opening it makes it ask, which is why it runs off the main thread
    nonisolated private static func checkFolder(_ path: String) -> PermissionState {
        guard let dir = opendir(path) else { return errno == EPERM || errno == EACCES ? .missing : .unknown }
        closedir(dir)
        return .granted
    }

    /// System Events automation (with it Modo knows which apps are open and closes them)
    nonisolated private static func automationStatus(ask: Bool) -> OSStatus {
        let bundleID = "com.apple.systemevents"
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        func query() -> OSStatus { AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask) }
        let status = query()
        // macOS can only answer for a running app. System Events is a background app that often isn't running yet,
        // which made a granted permission show as "not checked": start it quietly and ask again.
        guard status == OSStatus(procNotFound), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return status }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false; config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty { break }
        }
        return query()
    }

    nonisolated private static func state(of status: OSStatus) -> PermissionState {
        switch status {
        case noErr: .granted
        case OSStatus(errAEEventNotPermitted), OSStatus(errAEEventWouldRequireUserConsent): .missing
        default: .unknown         // e.g. System Events isn't running yet
        }
    }

    // MARK: Acciones

    func openFullDiskSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") }
    func openFolderSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") }
    func openAutomationSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
    func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    private func open(_ url: String) { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }

    /// The first time the app is opened: asks for what is missing and shows the permissions screen (only once)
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
