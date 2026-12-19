import AppKit
import Observation
import WebKit

/// Signing in to claude.ai from Modo, to read how much of the 5-hour session and the weekly limit is used.
///
/// - The user signs in themselves, in a window of claude.ai: Modo never sees the password. The session lives in WebKit's own
///   storage for this app (cookies), like in a browser. "Sign out" deletes it.
/// - The numbers are read with the page's own requests (from inside a claude.ai page, so no cookie is ever copied out).
///   Those addresses are internal to claude.ai: Anthropic doesn't document them and they may change.
/// - The result is written in the same file the Claude Code status line uses (`claude-usage.json`), so the rest of Modo reads one place.
@MainActor
@Observable
final class ClaudeWeb: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    static let shared = ClaudeWeb()

    enum State: Equatable { case signedOut, signedIn, failed(String) }
    private(set) var state: State
    private(set) var working = false

    @ObservationIgnored private var hidden: WKWebView?
    @ObservationIgnored private var loginView: WKWebView?
    @ObservationIgnored private var loginWindow: NSWindow?
    @ObservationIgnored private var loadWaiter: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var popups: [(view: WKWebView, window: NSWindow)] = []     // windows opened by the page (e.g. "Continue with Google")
    @ObservationIgnored private var lastFetch = Date.distantPast
    @ObservationIgnored private let flagKey = "claude.web.signedIn"
    @ObservationIgnored private let interval: TimeInterval = 120

    private override init() {
        state = UserDefaults.standard.bool(forKey: "claude.web.signedIn") ? .signedIn : .signedOut
        super.init()
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = "Version/17.5 Safari/605.1.15"      // so sign-in providers treat it like Safari
        config.preferences.javaScriptCanOpenWindowsAutomatically = true          // Google and Apple sign-in open a pop-up window
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 980, height: 720), configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }

    // MARK: - Sign in / out

    func signIn() {
        if let window = loginWindow { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let view = makeWebView()
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("Iniciar sesión en Claude")
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        loginView = view; loginWindow = window
        view.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func signOut() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        await store.removeData(ofTypes: types, for: records.filter { $0.displayName.contains("claude.ai") || $0.displayName.contains("anthropic.com") })
        hidden = nil
        UserDefaults.standard.set(false, forKey: flagKey)
        try? FileManager.default.removeItem(at: ClaudeUsage.file)
        state = .signedOut
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === loginWindow {
            loginWindow = nil; loginView = nil
            for popup in popups { popup.window.delegate = nil; popup.window.close() }
            popups = []
        } else if let i = popups.firstIndex(where: { $0.window === closing }) {
            popups.remove(at: i)
            Task { try? await Task.sleep(for: .seconds(1.5)); await probeLogin() }      // the user may have finished and closed it by hand
        }
    }

    // MARK: - Page loading (the login window and the small hidden page we read from)

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === hidden { loadWaiter?.resume(); loadWaiter = nil; return }
        if webView === loginView { Task { await probeLogin() } }        // on every page of the login window: are we in already?
    }

    /// The organizations answer says whether the session is open: if so, the login window is done
    private func probeLogin() async {
        guard let view = loginView else { return }
        let status = try? await view.callAsyncJavaScript("const r = await fetch('/api/organizations', {credentials: 'include'}); return r.status;", arguments: [:], in: nil, contentWorld: .page) as? Int
        guard status == 200 else { return }
        UserDefaults.standard.set(true, forKey: flagKey)
        state = .signedIn
        loginWindow?.close()
        await refresh(force: true)
    }

    // MARK: - Pop-up windows (the page opens one for "Continue with Google" / "Continue with Apple")

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard webView === loginView || popups.contains(where: { $0.view === webView }) else { return nil }
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 500, height: 680), configuration: configuration)      // the configuration it brings: the page talks to it
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let window = NSWindow(contentRect: popup.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = L("Iniciar sesión en Claude")
        window.contentView = popup
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups.append((popup, window))
        return popup
    }

    /// The page closes its own pop-up when it is done (sign-in finished)
    func webViewDidClose(_ webView: WKWebView) {
        guard let i = popups.firstIndex(where: { $0.view === webView }) else { return }
        let window = popups.remove(at: i).window
        window.delegate = nil; window.close()
        Task { try? await Task.sleep(for: .seconds(1.5)); await probeLogin() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if webView === hidden { loadWaiter?.resume(); loadWaiter = nil } }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if webView === hidden { loadWaiter?.resume(); loadWaiter = nil } }

    /// A tiny page on claude.ai's own address: it gives the requests the right origin without loading the whole app
    private func readyPage() async -> WKWebView {
        if let hidden { return hidden }
        let view = makeWebView()
        hidden = view
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loadWaiter = c
            view.load(URLRequest(url: URL(string: "https://claude.ai/robots.txt")!))
            Task { try? await Task.sleep(for: .seconds(15)); loadWaiter?.resume(); loadWaiter = nil }    // never wait forever
        }
        return view
    }

    // MARK: - Reading the usage

    /// Called from the stats loop; it only goes to the network every couple of minutes
    func refreshIfDue() { if state == .signedIn, Date().timeIntervalSince(lastFetch) >= interval { Task { await refresh(force: false) } } }

    func refresh(force: Bool) async {
        guard state == .signedIn || { if case .failed = state { return true } else { return false } }(), !working else { return }
        if !force, Date().timeIntervalSince(lastFetch) < interval { return }
        working = true; lastFetch = Date()
        defer { working = false }
        let page = await readyPage()
        let script = """
        const orgsRes = await fetch('/api/organizations', {credentials: 'include'});
        if (orgsRes.status === 401 || orgsRes.status === 403) return JSON.stringify({auth: orgsRes.status});
        if (!orgsRes.ok) return JSON.stringify({error: 'organizations ' + orgsRes.status});
        const orgs = await orgsRes.json();
        if (!Array.isArray(orgs) || orgs.length === 0) return JSON.stringify({error: 'no organization'});
        const org = orgs.find(o => Array.isArray(o.capabilities) && o.capabilities.includes('chat')) || orgs[0];
        const res = await fetch('/api/organizations/' + org.uuid + '/usage', {credentials: 'include'});
        if (!res.ok) return JSON.stringify({error: 'usage ' + res.status});
        return JSON.stringify({usage: await res.json()});
        """
        do {
            guard let text = try await page.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String,
                  let root = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { state = .failed(L("No pude leer la respuesta de Claude.")); return }
            if root["auth"] != nil {                              // the session ended: sign in again
                UserDefaults.standard.set(false, forKey: flagKey); state = .signedOut; hidden = nil; return
            }
            if let error = root["error"] as? String { state = .failed(error); return }
            guard let usage = root["usage"] as? [String: Any], Self.save(usage) else { state = .failed(L("No reconozco la respuesta de Claude.")); return }
            state = .signedIn
        } catch {
            state = .failed(L("No pude conectar con claude.ai."))
        }
    }

    // MARK: - From claude.ai's answer to Modo's file

    private static let dateParsers: [ISO8601DateFormatter] = {
        let a = ISO8601DateFormatter(); a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let b = ISO8601DateFormatter(); b.formatOptions = [.withInternetDateTime]
        return [a, b]
    }()

    /// Writes the 5-hour and weekly windows in the same shape Claude Code's status line gives (`used_percentage`, `resets_at` in epoch seconds)
    static func save(_ usage: [String: Any]) -> Bool {
        func window(_ key: String) -> [String: Any]? {
            guard let w = usage[key] as? [String: Any], let pct = (w["utilization"] as? NSNumber)?.doubleValue,
                  let text = w["resets_at"] as? String, let date = dateParsers.compactMap({ $0.date(from: text) }).first else { return nil }
            return ["used_percentage": pct, "resets_at": Int(date.timeIntervalSince1970)]
        }
        var out: [String: Any] = [:]
        if let w = window("five_hour") { out["five_hour"] = w }
        if let w = window("seven_day") { out["seven_day"] = w }
        guard !out.isEmpty, let data = try? JSONSerialization.data(withJSONObject: out) else { return false }
        try? FileManager.default.createDirectory(at: ClaudeUsage.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: ClaudeUsage.file, options: .atomic)) != nil
    }

    /// Only for the test harness: does a script-opened window get a pop-up window of its own (instead of "Popup was blocked")?
    func popupTest() async -> String {
        let view = makeWebView()
        loginView = view                       // the pop-up rule only serves the login window
        view.loadHTMLString("<html><body>x</body></html>", baseURL: URL(string: "https://claude.ai/")!)
        try? await Task.sleep(for: .seconds(1))
        let opened = try? await view.callAsyncJavaScript("const w = window.open('about:blank', 'p', 'width=400,height=500'); return w !== null;", arguments: [:], in: nil, contentWorld: .page) as? Bool
        try? await Task.sleep(for: .milliseconds(500))
        let windows = popups.count
        for popup in popups { popup.window.delegate = nil; popup.window.close() }
        popups = []; loginView = nil
        return "window.open devolvió \(opened.map { $0 ? "una ventana" : "null (bloqueada)" } ?? "error") | ventanas emergentes de Modo: \(windows)"
    }

    /// Only for the test harness: does the page load and does the anonymous request answer as expected? (no account involved)
    func transportTest() async -> String {
        let page = await readyPage()
        let r = try? await page.callAsyncJavaScript("const r = await fetch('/api/organizations', {credentials: 'include'}); const t = await r.text(); return r.status + ' | ' + (r.headers.get('content-type') ?? '') + ' | ' + t.slice(0, 90).replace(/\\s+/g, ' ');", arguments: [:], in: nil, contentWorld: .page)
        hidden = nil
        return (r as? String) ?? "sin respuesta"
    }
}
