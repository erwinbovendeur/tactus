import AppKit
import AVFoundation
import BeatEngine
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let store = UserDefaults.standard
    private let conductor = Conductor()
    private let audio = AudioInput()
    private let dock = DockIcon(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
    private let menuBar = MenuBarItem()
    private var panel: TouchPanel!
    private var web: TouchWebView!
    private var grip: Grip!
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var pageReady = false
    private var micDenied = false
    private var ticks = 0

    private let baseSize = NSSize(width: 640, height: 440)

    // MARK: Start

    func applicationDidFinishLaunching(_ n: Notification) {
        store.register(defaults: ["range": 1, "stopOnSilence": true, "threshold": -50.0, "release": 2.0,
                                  "lead": 0.0, "channel": 0, "zoom": 1.0])
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "MIDI clock running")
        NSApp.dockTile.contentView = dock
        dock.show(bpm: 0, beat: 0, running: false, sync: .idle)
        menuBar.show(bpm: 0, beat: 0, running: false, sync: .idle)
        menuBar.onClick = { [weak self] in self?.togglePanel() }
        menuBar.menu = { [weak self] in
            let m = self?.controlMenu() ?? NSMenu()
            m.addItem(.separator())
            m.addItem(withTitle: "Quit Tactus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            return m
        }
        buildMenu()
        buildPanel()
        applySettings()

        audio.onAudio = { [conductor] x, t in conductor.audio(x, at: t) }
        audio.onDevicesChanged = { [weak self] in self?.devicesChanged() }
        conductor.midi.onChange = { [weak self] in self?.applyMidi(); self?.sendConfig() }
        applyMidi()

        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                self.micDenied = !ok
                if ok { self.startAudio() }
                self.sendConfig()
            }
        }
        timer = Timer(timeInterval: 1.0 / 30, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        RunLoop.main.add(timer!, forMode: .common)
    }

    func applicationWillTerminate(_ n: Notification) {
        audio.stop()
        conductor.shutdown()
    }

    private func buildMenu() {
        let bar = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        menu.addItem(withTitle: "Hide Tactus", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "Quit Tactus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        bar.addItem(item)
        NSApp.mainMenu = bar
    }

    private func buildPanel() {
        panel = TouchPanel(contentRect: NSRect(origin: .zero, size: baseSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false

        let conf = WKWebViewConfiguration()
        conf.userContentController.add(self, name: "tactus")
        web = TouchWebView(frame: NSRect(origin: .zero, size: baseSize), configuration: conf)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")

        let root = NSView(frame: NSRect(origin: .zero, size: baseSize))
        root.wantsLayer = true
        root.layer?.cornerRadius = 22
        root.layer?.masksToBounds = true
        web.autoresizingMask = [.width, .height]
        root.addSubview(web)
        grip = Grip(frame: .zero)
        grip.onMoved = { [weak self] in
            guard let self else { return }
            self.store.set(NSStringFromPoint(self.panel.frame.origin), forKey: "origin")
        }
        root.addSubview(grip)
        panel.contentView = root
        layoutPanel()

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        panel.orderFrontRegardless()
    }

    /// Just above the Dock by default; otherwise wherever you placed the panel.
    private func layoutPanel() {
        let z = store.double(forKey: "zoom")
        let size = NSSize(width: baseSize.width * z, height: baseSize.height * z)
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: area.midX - size.width / 2, y: area.minY + 10)
        if let saved = store.string(forKey: "origin") {
            let p = NSPointFromString(saved)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(NSRect(origin: p, size: size).insetBy(dx: 60, dy: 60)) }) { origin = p }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        web.pageZoom = CGFloat(z)
        grip.frame = NSRect(x: size.width / 2 - 100 * z, y: size.height - 26 * z, width: 200 * z, height: 26 * z)
    }

    // MARK: Dock and menu bar

    /// Tap on the Dock icon: show or hide the panel.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        togglePanel()
        return false
    }

    private func togglePanel() {
        if panel.isVisible { panel.orderOut(nil) } else { layoutPanel(); panel.orderFrontRegardless() }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { controlMenu() }

    private func controlMenu() -> NSMenu {
        let s = conductor.snapshot(), m = NSMenu()
        m.addItem(withTitle: s.enabled ? "Stop clock" : "Start clock", action: #selector(menuToggle), keyEquivalent: "").target = self
        m.addItem(withTitle: s.hold ? "Follow the music" : "Hold tempo", action: #selector(menuHold), keyEquivalent: "").target = self
        return m
    }

    @objc private func menuToggle() { conductor.setEnabled(!conductor.snapshot().enabled) }
    @objc private func menuHold() { conductor.setHold(!conductor.snapshot().hold) }

    // MARK: Audio and MIDI

    private func startAudio() {
        guard !micDenied else { return }
        let ok = audio.start(uid: store.string(forKey: "device"), channel: store.integer(forKey: "channel"))
        if ok { conductor.inputStarted(sampleRate: audio.sampleRate) } else { conductor.inputLost() }
        sendConfig()
    }

    private func devicesChanged() {
        // The default input may have changed; only restart an explicitly chosen device if it was gone.
        if store.string(forKey: "device") == nil || !audio.isHealthy { startAudio() } else { sendConfig() }
    }

    private var chosenMidi: Set<Int32> {
        Set((store.array(forKey: "midi") as? [Int] ?? []).map { Int32(truncatingIfNeeded: $0) })
    }

    private func applyMidi() { conductor.midi.select(chosenMidi) }

    private func applySettings() {
        conductor.configure(range: TempoRange(rawValue: store.integer(forKey: "range")) ?? .normal,
                            stopOnSilence: store.bool(forKey: "stopOnSilence"),
                            threshold: store.double(forKey: "threshold"),
                            release: store.double(forKey: "release"),
                            leadMs: store.double(forKey: "lead"))
    }

    // MARK: Panel ↔ app

    @objc private func refresh() {
        let s = conductor.snapshot()
        dock.show(bpm: s.bpm, beat: s.beat, running: s.running, sync: s.sync)
        menuBar.show(bpm: s.bpm, beat: s.beat, running: s.running, sync: s.sync)
        ticks += 1
        // Every 2 s: is the audio device still there, and still running at the same sample rate?
        if ticks % 60 == 0 && !micDenied && audio.current != nil && !audio.isHealthy { startAudio() }
        guard pageReady, panel.isVisible else { return }
        call("state", ["bpm": s.bpm, "beat": s.beat, "phase": s.phase, "conf": s.confidence, "level": max(s.level, -100),
                       "running": s.running, "enabled": s.enabled, "hold": s.hold, "silent": s.silent,
                       "manual": s.manual, "sync": s.sync.rawValue, "range": s.range.rawValue])
    }

    private func sendConfig() {
        guard pageReady else { return }
        let chosen = chosenMidi
        call("config", [
            "devices": AudioInput.devices().map { ["uid": $0.uid, "name": $0.name, "channels": $0.channels] as [String: Any] },
            "device": store.string(forKey: "device") ?? "",
            "active": audio.current?.name ?? "",
            "activeChannels": audio.current?.channels ?? 0,
            "channel": store.integer(forKey: "channel"),
            "midi": MidiOut.destinations().map { ["id": Int($0.id), "name": $0.name, "on": chosen.contains($0.id)] as [String: Any] },
            "stopOnSilence": store.bool(forKey: "stopOnSilence"),
            "threshold": store.double(forKey: "threshold"),
            "release": store.double(forKey: "release"),
            "lead": store.double(forKey: "lead"),
            "zoom": store.double(forKey: "zoom"),
            "micDenied": micDenied,
        ])
    }

    private func call(_ fn: String, _ arg: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: arg), let j = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("Tactus.\(fn)(\(j))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        sendConfig()
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let cmd = m["cmd"] as? String else { return }
        let num = (m["value"] as? NSNumber)?.doubleValue ?? 0
        let age = min(max((m["age"] as? NSNumber)?.doubleValue ?? 0, 0), 0.2)
        switch cmd {
        case "tap": conductor.tap(age: age)
        case "one": conductor.markDownbeat(age: age)
        case "scale": conductor.scaleTempo(num)
        case "hold": conductor.setHold(num != 0)
        case "enabled": conductor.setEnabled(num != 0)
        case "auto": conductor.automatic()
        case "hide": panel.orderOut(nil)
        case "quit": NSApp.terminate(nil)
        case "privacy":
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        case "device":
            let uid = m["value"] as? String ?? ""
            store.set(uid.isEmpty ? nil : uid, forKey: "device")
            store.set(0, forKey: "channel")
            startAudio()
        case "channel":
            store.set(Int(num), forKey: "channel")
            startAudio()
        case "midi":
            var ids = chosenMidi
            let id = Int32(truncatingIfNeeded: Int(num))
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            store.set(ids.map { Int($0) }, forKey: "midi")
            applyMidi(); sendConfig()
        case "zoom":
            store.set(min(max(num, 0.8), 2), forKey: "zoom")
            store.removeObject(forKey: "origin")
            layoutPanel(); sendConfig()
        case "range", "stopOnSilence", "threshold", "release", "lead":
            if cmd == "stopOnSilence" { store.set(num != 0, forKey: cmd) }
            else if cmd == "range" { store.set(Int(num), forKey: cmd) }
            else { store.set(num, forKey: cmd) }
            applySettings(); sendConfig()
        default: break
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
