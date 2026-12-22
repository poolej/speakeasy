// Speakeasy: a Mac window around the writing page (index.html), and the keeper of the
// speech server (server.py). It starts the server when it opens and stops it when it quits.
// Built by make_app.sh, which records where Python and this project are in Info.plist.
import Cocoa
import WebKit
import AVFoundation

func setting(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandlerWithReply, AVSpeechSynthesizerDelegate, NSMenuDelegate {
    let port = setting("LDPort") ?? "8765"
    lazy var home = URL(string: "http://127.0.0.1:\(port)/")!
    var window: NSWindow!
    var web: WKWebView!
    var server: Process?
    var serverStarted = Date()
    var pageShown = false, quitting = false
    var titleWatch: NSKeyValueObservation?
    var meeting: AnyObject?          // a MeetingTap while meeting mode is on
    let synth = AVSpeechSynthesizer()
    var speakDone: ((Any?, String?) -> Void)?
    var unfilled: NSRect?            // the window's size before it filled the screen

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
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "speech")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "window")
        synth.delegate = self
        web = WKWebView(frame: .zero, configuration: config)
        let size = UserDefaults.standard.double(forKey: "textSize"); if size > 0 { web.pageZoom = min(3, max(0.5, size)) }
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
        // open filling the screen, as Option-clicking the green button does (menu bar and Dock
        // stay); the size it had before is what Full screen goes back to
        if let screen = window.screen ?? NSScreen.main, window.frame != screen.visibleFrame {
            unfilled = window.frame
            window.setFrame(screen.visibleFrame, display: false)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        titleWatch = web.observe(\.title) { [weak self] v, _ in
            if let t = v.title, !t.isEmpty { self?.window.title = t } }
        say("I'd like to hear what you have to say :)")
        serverIsUp { up in
            if !up { self.startServer() }
            self.waitForServer()
        }
    }
    static let ink = NSColor(srgbRed: 27/255, green: 28/255, blue: 31/255, alpha: 1)   // #1b1c1f, the same as the page

    func say(_ text: String) {
        web.loadHTMLString("<title>Speakeasy</title><body style='margin:0;height:100vh;display:flex;align-items:center;justify-content:center;background:#1b1c1f;color:#98958f;font:16px -apple-system'>\(text)</body>", baseURL: nil)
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
        if m.name == "speech" { return speech(m.body as? [String: Any] ?? [:], replyHandler) }
        if m.name == "window" {
            if m.body as? String == "fill" { fillScreen(nil) }
            return replyHandler(["filled": isFilled], nil)
        }
        guard #available(macOS 14.2, *) else { return replyHandler(["error": "Listening to multiple speakers needs macOS 14.2 or later."], nil) }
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

    // MARK: read back, in the voice chosen in the Speech menu
    func speech(_ body: [String: Any], _ reply: @escaping (Any?, String?) -> Void) {
        if let text = body["say"] as? String {
            finishSpeaking()
            let u = AVSpeechUtterance(string: text)
            u.voice = readingVoice()
            speakDone = reply
            synth.speak(u)
        } else {
            synth.stopSpeaking(at: .immediate)
            finishSpeaking()
            reply(["ok": true], nil)
        }
    }
    func finishSpeaking() { speakDone?(["ok": true], nil); speakDone = nil }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finishSpeaking() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finishSpeaking() }

    /// English voices worth listening to: Premium first, then Enhanced (System Settings >
    /// Accessibility > Read & Speak > System voice > Manage Voices adds more)
    func goodVoices() -> [AVSpeechSynthesisVoice] {
        let en = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        return en.filter { $0.quality == .premium }.sorted { $0.name < $1.name }
             + en.filter { $0.quality == .enhanced }.sorted { $0.name < $1.name }
    }
    func readingVoice() -> AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: "voice"), id != "system" { return AVSpeechSynthesisVoice(identifier: id) }
        if UserDefaults.standard.string(forKey: "voice") == "system" { return nil }
        return goodVoices().first
    }
    // Speech > Microphone: the page knows the microphones (by its own ids), so the list is
    // fetched as the Speech menu opens, ready by the time the submenu is shown
    var mics: [[String: Any]] = []
    func menuWillOpen(_ menu: NSMenu) {
        guard menu.title == "Speech" else { return }
        web.callAsyncJavaScript("return await micChoices()", arguments: [:], in: nil, in: .page) { [weak self] r in
            if case .success(let v) = r, let list = v as? [[String: Any]] { self?.mics = list }
        }
    }
    func micMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        if mics.isEmpty { let i = NSMenuItem(title: "Listen once (⌘L) to see them", action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        for m in mics {
            let i = NSMenuItem(title: m["label"] as? String ?? "Microphone", action: #selector(pickMic(_:)), keyEquivalent: "")
            i.representedObject = m["id"]; i.target = self; i.state = (m["on"] as? Bool ?? false) ? .on : .off
            menu.addItem(i)
        }
    }
    @objc func pickMic(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        web.callAsyncJavaScript("await pickMic(id)", arguments: ["id": id], in: nil, in: .page) { _ in }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {         // the Voice submenu, rebuilt each time it opens
        if menu.title == "Microphone" { micMenu(menu); return }
        guard menu.title == "Voice" else { return }
        menu.removeAllItems()
        let current = readingVoice()?.identifier ?? "system"
        let sys = NSMenuItem(title: "System Voice", action: #selector(pickVoice(_:)), keyEquivalent: "")
        sys.representedObject = "system"; sys.target = self; sys.state = current == "system" ? .on : .off
        menu.addItem(sys)
        let voices = goodVoices()
        if !voices.isEmpty { menu.addItem(.separator()) }
        for v in voices {
            let i = NSMenuItem(title: "\(v.name) (\(v.quality == .premium ? "Premium" : "Enhanced"))", action: #selector(pickVoice(_:)), keyEquivalent: "")
            i.representedObject = v.identifier; i.target = self; i.state = v.identifier == current ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())
        let more = NSMenuItem(title: "Get More Voices…", action: #selector(moreVoices), keyEquivalent: ""); more.target = self
        menu.addItem(more)
    }
    @objc func pickVoice(_ i: NSMenuItem) {
        UserDefaults.standard.set(i.representedObject as? String, forKey: "voice")
        let u = AVSpeechUtterance(string: "This is how I'll read back your writing."); u.voice = readingVoice()
        synth.stopSpeaking(at: .immediate); synth.speak(u)
    }
    @objc func moreVoices() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!)
    }
    @objc func readLast() { web.evaluateJavaScript("readBack('last')") }
    @objc func readAll() { web.evaluateJavaScript("readBack('all')") }
    @objc func stopReading() { synth.stopSpeaking(at: .immediate) }
    @objc func voiceCommands() { web.evaluateJavaScript("showCommands()") }
    @objc func listen() { web.evaluateJavaScript("toggle()") }
    @objc func newDocument() { web.evaluateJavaScript("newDoc('')") }
    @objc func versions() { web.evaluateJavaScript("showVersions()") }
    @objc func saveVersion() { web.evaluateJavaScript("saveVersion()") }
    @objc func saveAs() { web.evaluateJavaScript("saveAs()") }
    @objc func openDocuments() { web.evaluateJavaScript("openDocuments()") }
    @objc func copyAll() {
        web.evaluateJavaScript("textToCopy()") { [weak self] r, _ in
            guard let text = r as? String else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            self?.web.evaluateJavaScript("copiedAll(textToCopy())")
        }
    }
    @objc func multi() { web.evaluateJavaScript("toggleMulti()") }

    // MARK: filling the screen without macOS full screen
    var isFilled: Bool { window.frame == (window.screen ?? NSScreen.main)?.visibleFrame }
    @objc func fillScreen(_ sender: Any?) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        if isFilled {
            let back = unfilled ?? NSRect(x: 0, y: 0, width: 1000, height: 720)
            window.setFrame(back, display: true, animate: true)
            if unfilled == nil { window.center() }
            unfilled = nil
        } else {
            unfilled = window.frame
            window.setFrame(screen.visibleFrame, display: true, animate: true)
        }
        web.evaluateJavaScript("windowFilled(\(isFilled))")
    }
    func windowDidResize(_ n: Notification) { web?.evaluateJavaScript("windowFilled(\(isFilled))") }

    // MARK: menus
    @objc func bigger() { setSize(min(3, web.pageZoom * 1.1)) }
    @objc func smaller() { setSize(max(0.5, web.pageZoom / 1.1)) }
    @objc func actualSize() { setSize(1) }
    func setSize(_ z: CGFloat) { web.pageZoom = z; UserDefaults.standard.set(Double(z), forKey: "textSize") }   // kept for next time
    @objc func showDrafts() {
        let docs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Speakeasy")
        NSWorkspace.shared.open(docs)
    }
    /// The corrections list lives next to the program (the server makes it on first start).
    @objc func editCorrections() {
        guard let file = project?.appendingPathComponent("corrections.txt") else { return }
        if !FileManager.default.fileExists(atPath: file.path) {
            try? "# Speakeasy corrections: what Whisper writes -> what it should be. One per line.\n".write(to: file, atomically: true, encoding: .utf8)
        }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([file], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
    }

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
        menu("File", [item("New Document", #selector(newDocument), "n", mine: true),
                      item("List Documents…", #selector(openDocuments), "o", mine: true), .separator(),
                      item("Save Version", #selector(saveVersion), "s", mine: true),
                      item("Save As…", #selector(saveAs), "s", [.command, .shift], mine: true),
                      item("Earlier Versions…", #selector(versions), mine: true), .separator(),
                      item("Show Documents in Finder", #selector(showDrafts), mine: true), .separator(),
                      item("Close", #selector(NSWindow.performClose(_:)), "w")])
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            item("Copy All", #selector(copyAll), "c", [.command, .option], mine: true), .separator(),
            item("Corrections…", #selector(editCorrections), mine: true)])
        menu("View", [
            item("Actual Size", #selector(actualSize), "0", mine: true), item("Zoom In", #selector(bigger), "=", mine: true),
            item("Zoom Out", #selector(smaller), "-", mine: true), .separator(),
            item("Full Screen", #selector(fillScreen(_:)), "f", [.command, .control], mine: true)])
        let voice = NSMenuItem(title: "Voice", action: nil, keyEquivalent: ""); let voices = NSMenu(title: "Voice")
        voices.delegate = self; voice.submenu = voices
        let mic = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: ""); let micList = NSMenu(title: "Microphone")
        micList.delegate = self; mic.submenu = micList
        menu("Speech", [
            // no key equivalents for listening: the page handles ⌘L and ⇧⌘L itself, and both would toggle twice
            item("Start or Stop Listening (⌘L)", #selector(listen), mine: true), mic, .separator(),
            item("Read Back Paragraph", #selector(readLast), "r", mine: true),
            item("Read Back Everything", #selector(readAll), "r", [.command, .shift], mine: true),
            item("Stop Reading", #selector(stopReading), ".", mine: true), .separator(), voice, .separator(),
            // no key equivalent here: the page handles ⇧⌘L itself, and both would toggle it twice
            item("Listen to Multiple Speakers (⇧⌘L)", #selector(multi), mine: true), .separator(),
            item("List Commands…", #selector(voiceCommands), "/", mine: true)])
        bar.items.last?.submenu?.delegate = self      // fetches the microphones as it opens
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        NSApp.windowsMenu = bar.items.last?.submenu
        menu("Help", [item("List Commands…", #selector(voiceCommands), mine: true)])
        NSApp.helpMenu = bar.items.last?.submenu
        NSApp.mainMenu = bar
    }
}

@main
enum Main {
    static let delegate = App()
    static func main() {
        // macOS adds "Start Dictation…" to every Edit menu; it starts Apple's dictation, not ours
        UserDefaults.standard.set(true, forKey: "NSDisabledDictationMenuItem")
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
