import SwiftUI

/// Where the disk space goes. It is computed with `du` in the background (at low priority) and only when the Disk panel is opened;
/// it takes about 20 s on a large disk, so the result is saved and shown instantly the following times.
@MainActor @Observable
final class DiskBreakdown {
    private(set) var measured: [String: Double] = [:]      // bytes per area
    private(set) var scanning = false
    private(set) var scannedAt: Date?

    func scanIfNeeded(force: Bool = false) {
        guard !scanning else { return }
        if !force, let at = scannedAt, Date().timeIntervalSince(at) < 900 { return }
        scanning = true
        Task { await run() }
    }

    private func run() async {
        let home = NSHomeDirectory()
        let lib = home + "/Library"
        let zones: [(String, [String])] = [
            ("apps", ["/Applications", home + "/Applications"]),
            ("docs", [home + "/Desktop", home + "/Documents", home + "/Downloads"]),
            ("photos", [home + "/Pictures"]),
            ("music", [home + "/Music"]),
            ("movies", [home + "/Movies"]),
            ("icloud", [lib + "/Mobile Documents"]),
            ("mail", [lib + "/Mail"]),
            ("messages", [lib + "/Messages"]),
            ("developer", [lib + "/Developer"]),
            ("trash", [home + "/.Trash"]),
            ("macos", ["/System/Library", "/usr", "/bin", "/sbin"]),     // macOS itself (approximate)
            ("library", [lib]),                  // only to explain "System Data"
            ("home", [home]),
        ]
        await withTaskGroup(of: (String, Double).self) { group in
            for (key, paths) in zones { group.addTask { (key, await Self.size(of: paths)) } }
            for await (key, bytes) in group { measured[key] = bytes }
        }
        scannedAt = Date()
        scanning = false
    }

    /// Sum of `du -sk` over several paths (missing ones are ignored; what macOS doesn't let us read isn't counted)
    nonisolated private static func size(of paths: [String]) async -> Double {
        await Task.detached(priority: .utility) {
            let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
            guard !existing.isEmpty else { return 0 }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
            process.arguments = ["-skx"] + existing
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return 0 }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").reduce(0.0) {
                $0 + (Double($1.split(separator: "\t").first ?? "") ?? 0) * 1024
            }
        }.value
    }

    /// The categories as macOS Settings → Storage splits them, from largest to smallest and the free space last:
    /// - Applications: /Applications and the apps' data (the user's Library, without Developer, Mail, Messages or iCloud)
    /// - Documents: the rest of the home folder (Desktop, Documents, Downloads and any other file)
    /// - System Data: everything left over up to the used space
    func parts(total: Double, free: Double) -> [(label: String, value: Double, color: Color)] {
        guard let home = measured["home"], let lib = measured["library"] else { return [] }
        func m(_ key: String) -> Double { measured[key] ?? 0 }
        let used = max(0, total - free)
        let appData = max(0, lib - m("developer") - m("icloud") - m("mail") - m("messages"))
        let documents = max(0, home - lib - m("photos") - m("music") - m("movies") - m("trash"))
        var list: [(String, Double, Color)] = [
            (L("Aplicaciones"), m("apps") + appData, Theme.cpu), (L("Documentos"), documents, Theme.temp),
            (L("Desarrollador"), m("developer"), Color(red: 0.55, green: 0.45, blue: 0.7)),
            (L("Fotos"), m("photos"), Theme.power), (L("Música"), m("music"), Theme.good), (L("Películas"), m("movies"), Theme.bad),
            ("iCloud Drive", m("icloud"), Theme.disk), ("Mail", m("mail"), Theme.ram), (L("Mensajes"), m("messages"), Theme.gpu),
            (L("Papelera"), m("trash"), Theme.warn), ("macOS", m("macos"), Color(red: 0.45, green: 0.5, blue: 0.6)),
        ]
        let known = list.reduce(0) { $0 + $1.1 }
        list.append((L("Datos del sistema"), max(0, used - known), Color(red: 0.62, green: 0.63, blue: 0.68)))
        var result = list.filter { $0.1 >= 200_000_000 }.sorted { $0.1 > $1.1 }
        result.append((L("Libre"), free, Color.primary.opacity(0.22)))
        return result
    }
}
