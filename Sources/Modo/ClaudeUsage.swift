import Foundation
import ModoKit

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
