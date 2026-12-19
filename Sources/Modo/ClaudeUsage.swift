import Foundation
import ModoKit
@preconcurrency import UserNotifications

/// Claude's usage limits (the 5-hour session and the week), as Claude Code gives them to its status line.
/// Modo adds a tiny status line (`modo claude-usage on`) that saves them in `claude-usage.json`; this reads that file.
/// Nothing here uses the network or any credential.
struct ClaudeUsage: Equatable {
    struct Window: Equatable {
        var percent: Double          // 0…100, as Claude Code reports it
        var resetsAt: Date
        var expired: Bool { resetsAt <= Date() }
        /// After the reset the window starts again from zero, even if Claude Code hasn't sent the new figure yet
        var shown: Double { expired ? 0 : min(max(percent, 0), 100) }
    }

    var session: Window?
    var week: Window?
    var updated: Date?               // when Claude Code last sent the data

    var hasData: Bool { session != nil || week != nil }

    static var file: URL { ModoPaths.data.appending(path: "claude-usage.json") }

    static func read(from url: URL = ClaudeUsage.file) -> ClaudeUsage {
        guard let data = try? Data(contentsOf: url), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ClaudeUsage() }
        func window(_ key: String) -> Window? {
            guard let w = root[key] as? [String: Any], let pct = (w["used_percentage"] as? NSNumber)?.doubleValue,
                  let at = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
            return Window(percent: pct, resetsAt: Date(timeIntervalSince1970: at))
        }
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return ClaudeUsage(session: window("five_hour"), week: window("seven_day"), updated: modified)
    }

    /// Whether Claude Code is sending its data to Modo: its status line is Modo's, someone else's, or there is none
    enum Link: Equatable { case unknown, connected, notConnected, otherStatusLine }

    static func link() -> Link {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json")
        guard let data = try? Data(contentsOf: url), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let line = root["statusLine"] as? [String: Any] else { return .notConnected }
        return (line["command"] as? String)?.contains("claude-statusline.sh") == true ? .connected : .otherStatusLine
    }

    /// «4 h 41 min», «6 d 1 h», «12 min»
    static func remaining(_ seconds: TimeInterval) -> String {
        let minutes = max(Int((seconds / 60).rounded(.up)), 1)
        let d = minutes / 1440, h = (minutes % 1440) / 60, m = minutes % 60
        if d > 0 { return "\(d) d \(h) h" }
        if h > 0 { return "\(h) h \(m) min" }
        return "\(m) min"
    }
}

// MARK: - Pace: how fast the limit is being used

extension ClaudeUsage {
    static let sessionLength: TimeInterval = 5 * 3600
    static let weekLength: TimeInterval = 7 * 86400

    enum Pace: Equatable {
        case tooEarly                    // too little time or use to say anything
        case onTrack                     // at this rate the limit isn't reached before the reset
        case fast(until: TimeInterval)   // at this rate the limit is reached in this many seconds, before the reset
        case reached
    }

    /// A straight-line estimate: what has been used so far, over the time that has passed in the window
    static func pace(_ window: Window, length: TimeInterval) -> Pace {
        if window.shown >= 100 { return .reached }
        let elapsed = window.elapsed(of: length)
        guard !window.expired, elapsed >= 10 * 60, window.shown >= 1 else { return .tooEarly }
        let untilFull = (100 - window.shown) / (window.shown / elapsed)
        return untilFull < window.resetsAt.timeIntervalSinceNow ? .fast(until: untilFull) : .onTrack
    }
}

extension ClaudeUsage.Window {
    /// Seconds of the window that have already passed
    func elapsed(of length: TimeInterval) -> TimeInterval { min(max(length - resetsAt.timeIntervalSinceNow, 0), length) }
    func elapsedFraction(of length: TimeInterval) -> Double { elapsed(of: length) / length }
}

// MARK: - History (for the session curve)

/// One reading of the two limits, saved so the session's curve survives restarts.
struct ClaudeSample: Codable, Equatable {
    var t: TimeInterval          // epoch seconds
    var session: Double?         // percent
    var week: Double?

    private static var file: URL { ModoPaths.data.appending(path: "claude-history.json") }
    private static let keep: TimeInterval = 6 * 3600

    static func load() -> [ClaudeSample] {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([ClaudeSample].self, from: data) else { return [] }
        return trimmed(list)
    }

    static func save(_ list: [ClaudeSample]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: file, options: .atomic) }
    }

    static func trimmed(_ list: [ClaudeSample]) -> [ClaudeSample] {
        let cutoff = Date().timeIntervalSince1970 - keep
        return Array(list.filter { $0.t >= cutoff }.suffix(400))
    }
}

// MARK: - Alerts at 80 % and 95 %

/// A notification when a limit crosses 80 % or 95 %, once per window (it starts again after the reset).
/// The system asks for permission the first time one is about to be shown.
@MainActor
enum ClaudeAlerts {
    static let levels: [Double] = [80, 95]
    static let key = "claude.alerts"

    static var enabled: Bool { get { UserDefaults.standard.object(forKey: key) as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: key) } }

    static func check(_ usage: ClaudeUsage) {
        guard enabled, ProcessInfo.processInfo.environment["MODO_SNAPSHOT"] == nil, Bundle.main.bundleIdentifier != nil else { return }
        if let w = usage.session { check(w, name: L("tu sesión de 5 horas"), id: "session") }
        if let w = usage.week { check(w, name: L("tu semana"), id: "week") }
    }

    /// Which level to announce now, if any, given what was announced before in this window (`saved` = [window in minutes, level]).
    /// Each level is announced once per window; a new window (a different reset time) starts again.
    static func nextAlert(percent: Double, resetsAt: Date, saved: [Int]) -> (level: Int, saved: [Int])? {
        guard let level = levels.last(where: { percent >= $0 }).map(Int.init) else { return nil }
        let minute = Int(resetsAt.timeIntervalSince1970 / 60)                     // the reset time can wobble by seconds
        if saved.count == 2, abs(saved[0] - minute) <= 5, saved[1] >= level { return nil }
        return (level, [minute, level])
    }

    private static func check(_ window: ClaudeUsage.Window, name: String, id: String) {
        guard !window.expired else { return }
        let key = "claude.alert.\(id)"
        guard let next = nextAlert(percent: window.percent, resetsAt: window.resetsAt, saved: (UserDefaults.standard.array(forKey: key) as? [Int]) ?? []) else { return }
        UserDefaults.standard.set(next.saved, forKey: key)
        let level = Double(next.level)
        let content = UNMutableNotificationContent()
        content.title = L("Claude: %@ de %@", "\(Int(level)) %", name)
        content.body = L("Se reinicia en %@.", ClaudeUsage.remaining(window.resetsAt.timeIntervalSinceNow))
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(identifier: "claude-\(id)-\(Int(level))", content: content, trigger: nil))
        }
    }
}
