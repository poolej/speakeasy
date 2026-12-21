// Speakeasy: a Mac window around the writing page (index.html), and the keeper of the
// speech server (server.py). It starts the server when it opens and stops it when it quits.
// Built by make_app.sh, which records where Python and this project are in Info.plist.
import Cocoa
import WebKit

func setting(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    let port = setting("LDPort") ?? "8765"
    lazy var home = URL(string: "http://127.0.0.1:\(port)/")!
    var window: NSWindow!
    var web: WKWebView!
    var server: Process?
    var serverStarted = Date()
    var pageShown = false, quitting = false
    var titleWatch: NSKeyValueObservation?
    var meeting: AnyObject?          // a MeetingTap while meeting mode is on

    /// The project folder: where the app was built, or the folder the app is in now.
    lazy var project: URL? = {
        let beside = Bundle.main.bundleURL.deletingLastPathComponent()
        let built = setting("LDProject").map { URL(fileURLWithPath: $0) }
        return [beside, built].compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("server.py").path) }
    }()

    // MARK: opening
    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenus()
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true     // the page's Full screen button
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "meeting")
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.underPageBackgroundColor = Self.ink
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Speakeasy"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Self.ink
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 480, height: 320)
        window.contentView = web
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("main")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        titleWatch = web.observe(\.title) { [weak self] v, _ in
            if let t = v.title, !t.isEmpty { self?.window.title = t } }
        say("Loading the speech model. This takes a few seconds.")
        serverIsUp { up in
            if !up { self.startServer() }
            self.waitForServer()
        }
    }
    static let ink = NSColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1)

    func say(_ text: String) {
        web.loadHTMLString("<title>Speakeasy</title><body style='margin:0;height:100vh;display:flex;align-items:center;justify-content:center;background:#0d0d0d;color:#8a8a8a;font:16px -apple-system'>\(text)</body>", baseURL: nil)
    }

    // MARK: the speech server
    func serverIsUp(_ done: @escaping (Bool) -> Void) {
        let ask = URLRequest(url: home, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        URLSession.shared.dataTask(with: ask) { data, _, _ in
            let ours = data.flatMap { String(data: $0, encoding: .utf8) }?.contains("Speakeasy") ?? false
            DispatchQueue.main.async { done(ours) }
        }.resume()
    }

    func startServer() {
        guard let project = project, let python = setting("LDPython") else {
            return fail("Speakeasy can't find its folder.", "Its folder may have been moved or deleted. Run the Speakeasy install command again; your writing is in the drafts folder inside it.")
        }
        let log = project.appendingPathComponent("server.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["server.py"]
        p.currentDirectoryURL = project
        p.standardInput = FileHandle.nullDevice
        if let out = try? FileHandle(forWritingTo: log) { p.standardOutput = out; p.standardError = out }
        p.terminationHandler = { [weak self] dead in DispatchQueue.main.async { self?.serverStopped(dead) } }
        do { try p.run(); server = p; serverStarted = Date() }
        catch { fail("The speech server couldn't start.", error.localizedDescription) }
    }

    func waitForServer() {
        serverIsUp { up in
            if up {
                if !self.pageShown { self.pageShown = true; self.web.load(URLRequest(url: self.home)) }
            } else if self.server?.isRunning == true {
                if let log = self.project?.appendingPathComponent("server.log"), !self.pageShown,
                   (try? String(contentsOf: log, encoding: .utf8))?.contains("First run") == true, self.web.title != "Downloading" {
                    self.say("<title>Downloading</title>Downloading the speech model (about 1.6 GB). This happens once.")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.waitForServer() }
            }
        }
    }

    func serverStopped(_ dead: Process) {
        guard !quitting, dead === server else { return }
        server = nil
        // died while in use: start it again; the page keeps the text and saves once it's back
        if pageShown && Date().timeIntervalSince(serverStarted) > 20 { startServer(); waitForServer(); return }
        fail("The speech server stopped.", "Details are in \(project?.path ?? "")/server.log")
    }

    func fail(_ title: String, _ detail: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = detail
        a.addButton(withTitle: "Quit"); if pageShown { a.addButton(withTitle: "Keep Window Open") }
        if a.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    // MARK: quitting: finish listening and save first
    func windowShouldClose(_ w: NSWindow) -> Bool { NSApp.terminate(nil); return false }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateNow }
        guard pageShown else { stopServer(); return .terminateNow }
        quitting = true
        var answered = false
        func finish(_ saved: Bool) {
            if answered { return }; answered = true
            if !saved {
                let a = NSAlert(); a.messageText = "Your latest writing isn't saved."
                a.informativeText = "Speakeasy couldn't save it. You can go back and copy it somewhere safe."
                a.addButton(withTitle: "Go Back"); a.addButton(withTitle: "Quit Anyway")
                if a.runModal() == .alertFirstButtonReturn { quitting = false; return app.reply(toApplicationShouldTerminate: false) }
            }
            stopServer(); app.reply(toApplicationShouldTerminate: true)
        }
        let js = "if (recording) await stop(); clearTimeout(saveTimer); await save(); return locked || !docName || docText() === savedText;"
        web.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
            if case .success(let v) = r { finish(v as? Bool ?? false) } else { finish(false) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { finish(false) }
        return .terminateLater
    }

    func stopServer() { quitting = true; if let s = server, s.isRunning { s.terminate() } }

    // MARK: the page
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // macOS itself asks the person once; only this app's own page may use the microphone
        decisionHandler(origin.host == "127.0.0.1" && type == .microphone ? .grant : .deny)
    }
    func webView(_ w: WKWebView, decidePolicyFor nav: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = nav.request.url
        decisionHandler(u?.scheme == "about" || (u?.host == "127.0.0.1" && u?.port == home.port) ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { if pageShown { w.load(URLRequest(url: home)) } }

    // MARK: meeting mode: the page asks, the tap listens to the meeting app
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard #available(macOS 14.2, *) else { return replyHandler(["error": "Meeting mode needs macOS 14.2 or later."], nil) }
        switch m.body as? String {
        case "start":
            let tap = MeetingTap(server: home); tap.start(); meeting = tap
            replyHandler(["ok": true], nil)
        case "status":
            let tap = meeting as? MeetingTap
            replyHandler(["hearing": tap?.hearing ?? [], "ready": tap?.ready ?? false, "level": Double(tap?.level ?? 0)], nil)
        case "stop":
            guard let tap = meeting as? MeetingTap else { return replyHandler(["ok": true], nil) }
            meeting = nil
            tap.stop { replyHandler(["ok": true], nil) }
        default: replyHandler(nil, "unknown")
        }
    }

    // MARK: menus
    @objc func bigger() { web.pageZoom = min(3, web.pageZoom * 1.1) }
    @objc func smaller() { web.pageZoom = max(0.5, web.pageZoom / 1.1) }
    @objc func actualSize() { web.pageZoom = 1 }
    @objc func showDrafts() { if let p = project { NSWorkspace.shared.open(p.appendingPathComponent("drafts")) } }

    func buildMenus() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) { let top = NSMenuItem(), m = NSMenu(title: title); items.forEach(m.addItem); top.submenu = m; bar.addItem(top) }
        func item(_ t: String, _ a: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, mine: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; if mine { i.target = self }; return i }
        menu("Speakeasy", [
            item("About Speakeasy", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Hide Speakeasy", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(),
            item("Quit Speakeasy", #selector(NSApplication.terminate(_:)), "q")])
        menu("File", [item("Show Drafts in Finder", #selector(showDrafts), mine: true), .separator(), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        menu("View", [
            item("Actual Size", #selector(actualSize), "0", mine: true), item("Zoom In", #selector(bigger), "=", mine: true),
            item("Zoom Out", #selector(smaller), "-", mine: true), .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        NSApp.mainMenu = bar
        NSApp.windowsMenu = bar.items.last?.submenu
    }
}

@main
enum Main {
    static let delegate = App()
    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
