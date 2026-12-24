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
    private var speech: SpeechService?
    private var player: AnnouncementPlayer?
    /// Only with the argument --latency-probe (see LatencyProbe.swift).
    private let probe: LatencyProbe? = CommandLine.arguments.contains("--latency-probe") ? LatencyProbe() : nil
    private let printStatus = CommandLine.arguments.contains("--print-status")
    private var outputs: OutputManager?
    private var audioProblem: String?
    private var welcomeProblem = false
    private var preparingVoices = false
    private var hub: SettingsHub?
    private var hotkeys: HotkeyCenter?
    private let loginItem: LoginItem = SystemLoginItem()
    private var settingsWindow: SettingsWindowController?
    private var infoWindows: [InfoWindowController] = []
    private var silenced = false
    private var firstRun = FirstRun()
    private var testAnnouncementID: UInt64?
    private static let testText = "This is a test announcement."
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        statusItem.menu = menu
        menu.delegate = self
        let store = SettingsStore.standard()
        let storedText = store?.load()
        let stored = storedText.flatMap { AppSettings(json: $0) } ?? AppSettings()
        speech = SpeechService.standard(appVersion: version, voice: stored.voice, ratePercent: stored.ratePercent)
        let bridge = CoreBridge(store: store, sink: self)
        bridge.onStatus = { [weak self] in self?.apply($0) }
        bridge.onProblems = { [weak self] in self?.problems = $0; self?.rebuildMenu() }
        self.bridge = bridge
        let hub = SettingsHub(bridge: bridge)
        self.hub = hub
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
                done: { [weak self, weak bridge] id in
                    bridge?.announcementDone(id)
                    DispatchQueue.main.async { self?.announcementFinished(id) }
                }, probe: probe)
            self.player = player
            bridge.onAnnouncementOnCoreQueue = { [weak self] info in
                if info.text == AppDelegate.testText { DispatchQueue.main.async { self?.testAnnouncementID = info.id } }
                player.handle(info)
            }
        }
        engine.onConfigurationChange = { [weak outputs] in outputs?.configurationChanged() }
        directory.onChange = { [weak outputs] in outputs?.devicesChanged() }
        directory.startWatching()
        // The chosen output lives in the core settings. An old copy in the
        // preferences is read once, moved, and deleted below.
        let saved = LegacyOutputKey.launchUID(storedSettings: storedText, defaults: .standard)
        let initial = outputs.restore(uid: saved)
        if let saved { directory.watchAlive(uid: saved) }
        do {
            try bridge.start(initialOutput: initial)
            started = true
            hub.reload()
            LegacyOutputKey.migrate(defaults: .standard, hub: hub)
            speech?.configure(voice: hub.settings.voice, ratePercent: hub.settings.ratePercent)
            preparingVoices = true
            speech?.startBuilding { [weak self] in DispatchQueue.main.async { self?.preparingVoices = false; self?.rebuildMenu() } }
        } catch {
            engine.stop()
            apply(.failed)
            return
        }
        let center = HotkeyCenter(registrar: CarbonHotkeys()) { [weak self] action in self?.perform(action) }
        center.onFailureChange = { [weak self] in self?.rebuildMenu(); self?.settingsWindow?.refresh() }
        hotkeys = center
        hub.observe { [weak self] in self?.settingsChanged($0) }
        settingsChanged(hub.settings)
        apply(.startup)
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.bridge?.sleep() }
        notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.bridge?.wake() }
        if firstRun.launch(hub: hub) { showWelcome() }
    }

    /// Asks first. Cancel is the default button and Escape; the other button says what it does.
    private func confirmReset() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = ResetSettings.alertTitle
        alert.informativeText = ResetSettings.alertText
        alert.addButton(withTitle: StatusText.cancelTitle)
        let reset = alert.addButton(withTitle: ResetSettings.confirmTitle)
        reset.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func resetAllSettings() {
        guard let hub, confirmReset() else { return }
        player?.flush()
        let outcome = ResetSettings.perform(hub: hub, loginItem: loginItem)
        guard outcome.settingsReset else {
            let alert = NSAlert()
            alert.messageText = ResetSettings.failedTitle
            alert.informativeText = ResetSettings.failedText
            alert.addButton(withTitle: WindowText.close)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        // The hub told the observers: voice, volumes and hotkeys already follow the defaults.
        audioProblem = nil
        outputs?.choose(nil)
        settingsWindow?.refresh()
        rebuildMenu()
        if let reason = outcome.loginItemError {
            let alert = NSAlert()
            alert.messageText = LoginItemText.failure(reason)
            alert.addButton(withTitle: WindowText.close)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        firstRun = FirstRun()
        if firstRun.launch(hub: hub) { showWelcome() }
    }

    /// Voice, rate, volumes and hotkeys follow the settings at once.
    private func settingsChanged(_ s: AppSettings) {
        speech?.configure(voice: s.voice, ratePercent: s.ratePercent)
        player?.setLevels(tone: s.toneLevel, speech: s.speechLevel)
        hotkeys?.apply(s.hotkeys)
        rebuildMenu()
    }

    /// After the first output is chosen, the test announcement is followed by "Ready." (design.md section 8).
    private func announcementFinished(_ id: UInt64) {
        if firstRun.announcementFinished(id, testID: testAnnouncementID) { player?.preview("Ready.") }
    }

    private func installMainMenu() {
        // Command+Comma, Command+W and Command+Q work while the app is active.
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: MenuSpec.settingsTitle, action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(NSMenuItem(title: StatusText.quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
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
        // For the packaging smoke test only: the status text on standard output. It holds no personal data.
        if printStatus { print(label); fflush(stdout) }
        let symbol: String
        switch new.kind {
        case .running: symbol = new.mute.contains(.muted) ? "mic.slash.fill" : "mic.fill"
        case .noOutput, .outputLost: symbol = "speaker.slash"
        default: symbol = "mic.badge.ellipsis"
        }
        // The button carries the label; the image has none, so it is read once.
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private var menuInputs: MenuInputs {
        MenuInputs(status: status, problems: problems, audioProblem: audioProblem, welcomeProblem: welcomeProblem, preparingVoices: preparingVoices,
                   started: started, outputRunning: outputs?.phase == .running, settings: hub?.settings ?? AppSettings(),
                   outputs: CoreAudioDirectory.outputDevices(), chosenUID: outputs?.chosenUID, silenced: silenced,
                   hotkeyProblems: hotkeys.map { Array($0.failed).sorted { $0.rawValue < $1.rawValue } } ?? [])
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let inputs = menuInputs
        for item in menuItems(MenuSpec.entries(inputs), devices: inputs.outputs) { menu.addItem(item) }
    }

    private func menuItems(_ entries: [MenuEntry], devices: [OutputDevice]) -> [NSMenuItem] {
        entries.map { entry in
            switch entry {
            case .separator:
                return .separator()
            case .line(let text):
                let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
                item.isEnabled = false
                return item
            case .submenu(let title, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let sub = NSMenu(title: title)
                for child in menuItems(children, devices: devices) { sub.addItem(child) }
                item.submenu = sub
                return item
            case .action(let action, let title, let enabled, let checked, let shortcut):
                var key = ""
                if action == .openSettings { key = "," } else if action == .quit { key = "q" }
                let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: key)
                if let shortcut, let c = HotkeyText.menuCharacter(shortcut.code) {
                    item.keyEquivalent = c
                    var mask: NSEvent.ModifierFlags = []
                    if shortcut.mods & HotkeyCombo.command != 0 { mask.insert(.command) }
                    if shortcut.mods & HotkeyCombo.shift != 0 { mask.insert(.shift) }
                    if shortcut.mods & HotkeyCombo.control != 0 { mask.insert(.control) }
                    if shortcut.mods & HotkeyCombo.option != 0 { mask.insert(.option) }
                    item.keyEquivalentModifierMask = mask
                }
                item.target = self
                item.isEnabled = enabled
                if let checked { item.state = checked ? .on : .off }
                var device: OutputDevice?
                if case .chooseOutput(let uid?) = action { device = devices.first { $0.uid == uid } }
                item.representedObject = ActionBox(action, device: device)
                return item
            }
        }
    }

    final class ActionBox: NSObject {
        let action: MenuAction
        let device: OutputDevice?
        init(_ action: MenuAction, device: OutputDevice? = nil) { self.action = action; self.device = device }
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ActionBox else { return }
        switch box.action {
        case .speakStatus: bridge?.requestStatusSpeech()
        case .toggleSilence: toggleSilence()
        case .toggleTones: hub?.set("tones", !(hub?.settings.tones ?? true))
        case .toggleSpeech: hub?.set("speech", !(hub?.settings.speech ?? true))
        case .announce(let kind): hub?.set(kind.key, !kind.isOn(hub?.settings ?? AppSettings()))
        case .toggleReminder: toggleReminder()
        case .chooseOutput: chooseOutput(box.device)
        case .testAnnouncement: bridge?.requestTestAnnouncement()
        case .rebuildPhrases: rebuildPhrases()
        case .openSettings: openSettings(atOutput: false)
        case .resetSettings: resetAllSettings()
        case .openHelp: show(InfoWindowController.help())
        case .openWelcome: showWelcome()
        case .openAbout: show(InfoWindowController.about(version: version))
        case .quit: NSApp.terminate(nil)
        }
    }

    private func toggleSilence() {
        silenced.toggle()
        bridge?.setSilenced(silenced)
        rebuildMenu()
    }

    /// Stop what is playing, delete the stored phrases and make them again.
    /// The menu shows the Preparing voices line until it is done, then the
    /// finish is announced through the accessibility route, with no sound.
    private func rebuildPhrases() {
        guard let speech, !preparingVoices else { return }
        player?.stopSound()
        let started = speech.clearAndRebuild { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.preparingVoices = false
                self.rebuildMenu()
                NSAccessibility.post(element: self.statusItem.button ?? NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: StatusText.phrasesRebuilt,
                                                .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
        if started { preparingVoices = true; rebuildMenu() }
    }

    private func toggleReminder() {
        let on = !(hub?.settings.reminderOn ?? false)
        hub?.set(["reminder_host": on, "reminder_guest": on])
    }

    /// A global hotkey was pressed. None of them touches the device.
    private func perform(_ action: HotkeyAction) {
        switch action {
        case .speakStatus: bridge?.requestStatusSpeech()
        case .reminder: toggleReminder()
        case .silence: toggleSilence()
        }
    }

    // MARK: windows

    private func show(_ controller: InfoWindowController) {
        infoWindows.removeAll { $0.window?.isVisible != true }
        infoWindows.append(controller)
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Help and Privacy opened from Settings give focus back to their button on close.
    private func showFromSettings(_ controller: InfoWindowController, button: String) {
        controller.onClose = { [weak self] in self?.settingsWindow?.returnFocus(toID: button) }
        show(controller)
    }

    private func showWelcome() {
        show(InfoWindowController.welcome { [weak self] in self?.openSettings(atOutput: true) })
        // If no window could open, the menu says so in text, so the first run is never silent.
        welcomeProblem = infoWindows.last?.window?.isVisible != true
        rebuildMenu()
    }

    @objc private func openSettingsFromMenu() { openSettings(atOutput: false) }

    private func openSettings(atOutput: Bool) {
        guard let hub else { return }
        if settingsWindow == nil {
            var actions = SettingsActions()
            actions.outputs = { CoreAudioDirectory.outputDevices() }
            actions.chosenUID = { [weak self] in self?.outputs?.chosenUID }
            actions.chooseOutput = { [weak self] in self?.chooseOutput($0) }
            actions.testAnnouncement = { [weak self] in self?.bridge?.requestTestAnnouncement() }
            actions.testVoice = { [weak self] in self?.player?.preview("This is a test of the voice.") }
            actions.recordingChanged = { [weak self] on in self?.hotkeys?.setSuspended(on) }
            actions.hotkeyFailures = { [weak self] in self?.hotkeys?.failed ?? [] }
            actions.openHelp = { [weak self] in self?.showFromSettings(InfoWindowController.help(), button: "open_help") }
            actions.openPrivacy = { [weak self] in self?.showFromSettings(InfoWindowController.privacy(), button: "open_privacy") }
            actions.voices = VoiceChoice.installed()
            settingsWindow = SettingsWindowController(hub: hub, actions: actions, loginItem: loginItem, version: version)
        }
        guard let controller = settingsWindow else { return }
        controller.refresh()
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        if atOutput { controller.focusOutput() }
    }

    /// The user picked an output, or none (nil), from the menu or Settings.
    private func chooseOutput(_ device: OutputDevice?) {
        guard let device else {
            hub?.set("output_uid", "")
            audioProblem = nil
            outputs?.choose(nil)
            rebuildMenu()
            return
        }
        if device.isVocaster && !confirmVocasterOutput() { return }
        hub?.set("output_uid", device.uid)
        audioProblem = nil
        directory.watchAlive(uid: device.uid)
        outputs?.choose(device.uid)
        rebuildMenu()
        // First run: the test announcement, then "Ready." (design.md section 8).
        if firstRun.outputChosen(running: outputs?.phase == .running) { bridge?.requestTestAnnouncement() }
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
