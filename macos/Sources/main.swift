import AppKit

/// Menu bar app: shows the core's status, and plays tones and speech on the
/// output the user chose. Nothing plays until an output is chosen.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, AnnouncementSink {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var status = CoreStatus.startup
    private var problems: [Problem] = []
    private var started = false
    private var bridge: CoreBridge?
    private let engine = EngineSink()
    private let directory = CoreAudioDirectory()
    private let speech = SpeechService.standard(appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
    private var player: AnnouncementPlayer?
    /// Only with the argument --latency-probe (see LatencyProbe.swift).
    private let probe: LatencyProbe? = CommandLine.arguments.contains("--latency-probe") ? LatencyProbe() : nil
    private var outputs: OutputManager?
    private var audioProblem: String?
    private var preparingVoices = false
    private static let outputKey = "outputUID"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem.menu = menu
        menu.delegate = self
        let bridge = CoreBridge(store: SettingsStore.standard(), sink: self)
        bridge.onStatus = { [weak self] in self?.apply($0) }
        bridge.onProblems = { [weak self] in self?.problems = $0; self?.rebuildMenu() }
        self.bridge = bridge
        let outputs = OutputManager(
            sink: engine, directory: directory,
            report: { [weak bridge] in bridge?.outputChanged($0) },
            flush: { [weak self] in self?.player?.flush() },
            failed: { [weak self] _ in self?.audioProblem = StatusText.audioStartFailed; self?.rebuildMenu() },
            restarted: { [weak self] in self?.player?.replayCut() })
        self.outputs = outputs
        if let speech {
            let player = AnnouncementPlayer(
                sink: probe.map { ProbingSink(engine, probe: $0) } ?? engine, phrases: speech,
                done: { [weak bridge] in bridge?.announcementDone($0) }, probe: probe)
            self.player = player
            bridge.onAnnouncementOnCoreQueue = { player.handle($0) }
        }
        engine.onConfigurationChange = { [weak outputs] in outputs?.configurationChanged() }
        directory.onChange = { [weak outputs] in outputs?.devicesChanged() }
        directory.startWatching()
        let saved = UserDefaults.standard.string(forKey: AppDelegate.outputKey)
        let initial = outputs.restore(uid: saved)
        if let saved { directory.watchAlive(uid: saved) }
        do {
            try bridge.start(initialOutput: initial)
            started = true
            preparingVoices = true
            speech?.startBuilding { [weak self] in DispatchQueue.main.async { self?.preparingVoices = false; self?.rebuildMenu() } }
        } catch {
            engine.stop()
            apply(.failed)
            return
        }
        apply(.startup)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.bridge?.sleep() }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.bridge?.wake() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge?.shutdown()
        if let line = probe?.summary() { FileHandle.standardError.write(Data((line + "\n").utf8)) }
    }

    /// The sound is played on the core queue; the menu needs no line for it.
    func show(_ announcement: AnnouncementInfo) {}

    private func apply(_ new: CoreStatus) {
        status = new
        // After an internal error all sound stops.
        if new.kind == .failed { player?.flush(); engine.stop() }
        let label = StatusText.label(new)
        let symbol: String
        switch new.kind {
        case .running: symbol = new.mute.contains(.muted) ? "mic.slash.fill" : "mic.fill"
        case .noOutput, .outputLost: symbol = "speaker.slash"
        default: symbol = "mic.badge.ellipsis"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(systemSymbolName: "mic", accessibilityDescription: label)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func line(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        menu.addItem(line(StatusText.statusLine(status)))
        if let firmware = StatusText.firmwareLine(status) { menu.addItem(line(firmware)) }
        for problem in problems { menu.addItem(line(StatusText.problemLine(problem))) }
        if let audioProblem { menu.addItem(line(audioProblem)) }
        if preparingVoices { menu.addItem(line(StatusText.preparingVoices)) }
        let speak = NSMenuItem(title: StatusText.speakStatusItemTitle(started: started), action: #selector(speakStatus), keyEquivalent: "")
        speak.target = self
        speak.isEnabled = started
        menu.addItem(speak)
        // design.md section 2: Output, then Test announcement.
        menu.addItem(outputMenuItem())
        let test = NSMenuItem(title: StatusText.testAnnouncementTitle, action: #selector(testAnnouncement), keyEquivalent: "")
        test.target = self
        test.isEnabled = started && outputs?.phase == .running
        menu.addItem(test)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: StatusText.quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func speakStatus() { bridge?.requestStatusSpeech() }
    @objc private func testAnnouncement() { bridge?.requestTestAnnouncement() }

    private func outputMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: StatusText.outputMenuTitle, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: StatusText.outputMenuTitle)
        let none = NSMenuItem(title: StatusText.noOutputItem, action: #selector(chooseOutput(_:)), keyEquivalent: "")
        none.target = self
        none.state = outputs?.chosenUID == nil ? .on : .off
        sub.addItem(none)
        for device in CoreAudioDirectory.outputDevices() {
            let entry = NSMenuItem(title: StatusText.outputItemTitle(device), action: #selector(chooseOutput(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = device
            entry.state = outputs?.chosenUID == device.uid ? .on : .off
            sub.addItem(entry)
        }
        item.submenu = sub
        return item
    }

    @objc private func chooseOutput(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? OutputDevice else {
            UserDefaults.standard.removeObject(forKey: AppDelegate.outputKey)
            audioProblem = nil
            outputs?.choose(nil)
            rebuildMenu()
            return
        }
        if device.isVocaster && !confirmVocasterOutput() { return }
        UserDefaults.standard.set(device.uid, forKey: AppDelegate.outputKey)
        audioProblem = nil
        directory.watchAlive(uid: device.uid)
        outputs?.choose(device.uid)
        rebuildMenu()
    }

    /// Design section 8: the sheet that makes the user say yes to the
    /// Vocaster's own output. Cancel is the default button and Escape.
    private func confirmVocasterOutput() -> Bool {
        let alert = NSAlert()
        alert.messageText = StatusText.vocasterSheetTitle
        alert.informativeText = StatusText.vocasterSheetText
        alert.addButton(withTitle: StatusText.cancelTitle)
        alert.addButton(withTitle: StatusText.vocasterSheetUse)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
