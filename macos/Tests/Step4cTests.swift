import AppKit
import Foundation

// Step 4c tests: settings, menu, hotkeys, launch at login. The runner, the
// helpers (check, same, waitFor, tmp) and the audio fakes are in main.swift.

func realHub(_ name: String) -> (SettingsHub, CoreBridge, SettingsStore) {
    let st = SettingsStore(directory: tmp.appendingPathComponent(name, isDirectory: true))
    let b = CoreBridge(store: st, sink: RecordingSink(), callbackQueue: DispatchQueue(label: "test.\(name)"))
    try? b.start(initialOutput: Int32(AV_OUTPUT_NONE_CHOSEN))
    let h = SettingsHub(bridge: b)
    h.reload()
    return (h, b, st)
}

final class FakeRegistrar: HotkeyRegistrar {
    var registered: [Int: HotkeyCombo] = [:]
    var handlers: [Int: () -> Void] = [:]
    var refuse: Set<Int> = []
    var unregisterCalls = 0
    func register(id: Int, combo: HotkeyCombo, handler: @escaping () -> Void) -> Bool {
        if refuse.contains(id) { return false }
        registered[id] = combo; handlers[id] = handler; return true
    }
    func unregisterAll() { unregisterCalls += 1; registered = [:]; handlers = [:] }
}

final class FakeLogin: LoginItem {
    var status: LoginItemStatus = .off
    var calls: [Bool] = []
    var fail = false
    struct Refused: Error, LocalizedError { var errorDescription: String? { "Refused." } }
    func setEnabled(_ enabled: Bool) throws {
        if fail { throw Refused() }
        calls.append(enabled); status = enabled ? .on : .off
    }
}

final class CaptureSink: AudioSink {
    var running = true
    var isRunning: Bool { running }
    var tone: [Float] = [], speech: [Float] = []
    func start(deviceUID: String) throws {}
    func stop() {}
    func cancelPlayback() {}
    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void) { self.tone = tone; self.speech = speech }
}

final class KeyedSynth: Synthesiser {
    var keys: [CacheKey] = []
    func render(_ text: String, key: CacheKey, completion: @escaping (Result<[Float], Error>) -> Void) { keys.append(key); completion(.success([0.1])) }
}

func titles(_ entries: [MenuEntry]) -> [String] { entries.map { $0.title ?? "-" } }

func runStep4cTests() {
    _ = NSApplication.shared

    do {
        let (hub, b, st) = realHub("hub1")
        let d = hub.settings
        same(d.hotkeys.compactMap { $0 }.count, 0, "hotkeys are unset by default")
        check(!d.reminderOn && d.reminderSeconds == 30 && d.outputUID.isEmpty && d.voice.isEmpty, "defaults: reminder off, 30 s, no output, default voice")
        check(d.ratePercent == 100 && d.speechVolume == 100 && d.toneVolume == 100 && !d.welcomeSeen, "defaults: rate 100 percent, full volume sliders, welcome not seen")

        let uid = "AppleUSBAudioEngine:Vendor \"X\" / Y\\Z:1,2"
        same(hub.set("output_uid", uid), 0, "the core accepts an output identifier with quotes and slashes")
        same(hub.settings.outputUID, uid, "the identifier reads back unchanged")
        same(hub.set("voice", "com.apple.voice.compact.en-GB.Daniel"), 0, "voice accepted")
        same(hub.set("rate_percent", 135), 0, "rate step of five accepted")
        same(hub.set("rate_percent", 137), 3, "a rate that is not a step of five is refused")
        same(hub.settings.ratePercent, 135, "a refused change leaves the old value")
        same(hub.set("reminder_seconds", 4), 3, "interval below 5 refused")
        same(hub.set("reminder_seconds", 121), 3, "interval above 120 refused")
        same(hub.set("reminder_seconds", 5), 0, "interval 5 accepted")
        same(hub.set("speech_volume", 101), 3, "volume above 100 refused")
        same(hub.set(["reminder_host": true, "reminder_guest": true]), 0, "reminder on for both")
        check(hub.settings.reminderOn, "reminder reads as on")
        let combo = HotkeyCombo(code: 1, mods: HotkeyCombo.command | HotkeyCombo.shift)
        same(hub.set(HotkeyAction.speakStatus.key, combo.encoded), 0, "a hotkey is accepted")
        same(hub.settings.hotkeys[0], combo, "the hotkey reads back")
        same(hub.set(HotkeyAction.reminder.key, combo.encoded), 3, "the same combination for a second action is refused")
        same(hub.set(HotkeyAction.silence.key, HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.option).encoded), 3, "Control and Option together are refused by the core")
        same(hub.set(HotkeyAction.silence.key, HotkeyCombo(code: 1, mods: 0).encoded), 3, "a plain key is refused by the core")
        waitFor("settings stored") { st.load()?.contains("\"rate_percent\":135") == true }
        check(st.load()?.contains("hotkey_speak_status") == true, "the stored file holds the hotkey")
        b.shutdown()
        let again = CoreBridge(store: st, sink: RecordingSink(), callbackQueue: DispatchQueue(label: "test.hub1b"))
        try? again.start(initialOutput: Int32(AV_OUTPUT_NONE_CHOSEN))
        let h2 = SettingsHub(bridge: again); h2.reload()
        same(h2.settings.outputUID, uid, "the output identifier survives a restart")
        same(h2.settings.hotkeys[0], combo, "the hotkey survives a restart")
        again.shutdown()
    }

    do {
        // A corrupt or unknown version blob: defaults, a line of text, no crash.
        let st = SettingsStore(directory: tmp.appendingPathComponent("hub2", isDirectory: true))
        try? st.save("{\"version\":99}")
        let b = CoreBridge(store: st, sink: RecordingSink(), callbackQueue: DispatchQueue(label: "test.hub2"))
        var problems: [Problem] = []
        let lock = NSLock()
        b.onProblems = { lock.lock(); problems = $0; lock.unlock() }
        try? b.start(initialOutput: Int32(AV_OUTPUT_NONE_CHOSEN))
        waitFor("refusal reported") { lock.lock(); defer { lock.unlock() }; return problems.contains(.settingsRefused) }
        let h = SettingsHub(bridge: b); h.reload()
        same(h.settings, AppSettings(), "an unknown version falls back to the defaults")
        b.shutdown()
    }

    do {
        var text = "{\"voice\":\"\"}"
        var written: [String] = []
        let hub = SettingsHub(read: { text }, write: { written.append($0); text = "{\"voice\":\"x\"}"; return $0.contains("bad") ? 3 : 0 })
        var seen = 0
        hub.observe { _ in seen += 1 }
        hub.set("voice", "x")
        same(seen, 1, "a good change notifies once")
        hub.set("bad", 1)
        same(seen, 1, "a refused change does not notify")
        same(written.first, "{\"voice\":\"x\"}", "one key per change")
    }

    do {
        check(abs(AppSettings.speechRate(percent: 100) - 0.5) < 1e-6, "100 percent is the normal rate")
        check(AppSettings.speechRate(percent: 200) <= 1 && AppSettings.speechRate(percent: 50) >= 0.05, "the rate stays inside the system range")
        same(AppSettings.level(percent: 100), 1, "full slider is level 1, which is the peak cap")
        same(AppSettings.level(percent: 250), 1, "above the top is held at the top")
        same(AppSettings.level(percent: -4), 0, "below zero is silent")
        var s = AppSettings(); s.speechVolume = 50; s.toneVolume = 0
        same(s.speechLevel, 0.5, "speech level follows the slider"); same(s.toneLevel, 0, "tone level follows the slider")
    }

    do {
        let cap = CaptureSink()
        let source = FakeSource()
        source.cached["Host muted."] = [0.6, -0.6]
        let player = AnnouncementPlayer(sink: cap, phrases: source, done: { _ in })
        player.handle(info(1, "Host muted."))
        let fullTone = cap.tone.reduce(0) { max($0, abs($1)) }
        player.setLevels(tone: 0.5, speech: 0.25)
        player.handle(info(2, "Host muted."))
        check(abs(cap.tone.reduce(0) { max($0, abs($1)) } - fullTone / 2) < 1e-4, "the tone volume slider halves the tone")
        check(abs(cap.speech[0] - 0.15) < 1e-6, "the speech volume slider scales the speech")
        player.setLevels(tone: 5, speech: 5)
        player.handle(info(3, "Host muted."))
        check(cap.tone.reduce(0, { max($0, abs($1)) }) <= ToneBank.peakCap + 1e-6 && cap.speech[0] <= 0.6 + 1e-6, "a level above the top is held at the top")
        let quiet = CaptureSink(); quiet.running = false
        let source2 = FakeSource()
        let p2 = AnnouncementPlayer(sink: quiet, phrases: source2, done: { _ in })
        p2.preview("This is a test of the voice.")
        same(source2.liveText, [], "no live speech is made for Test voice with no output")
        let p3 = AnnouncementPlayer(sink: cap, phrases: source2, done: { _ in })
        p3.preview("This is a test of the voice.")
        same(source2.liveText, ["This is a test of the voice."], "Test voice makes live speech when an output runs")
    }

    do {
        let synth = KeyedSynth()
        let root = tmp.appendingPathComponent("voicecache", isDirectory: true)
        let key = CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")
        let service = SpeechService(cache: PhraseCache(root: root, key: key, synth: synth), live: synth,
                                    makeCache: { PhraseCache(root: root, key: $0, synth: synth) })
        same(service.configure(voice: "", ratePercent: 100), false, "nothing changed, nothing rebuilt")
        same(service.configure(voice: "v1", ratePercent: 100), true, "a new voice rebuilds")
        same(service.cache.key.voice, "v1", "the cache key holds the voice")
        same(service.configure(voice: "v1", ratePercent: 150), true, "a new rate rebuilds")
        check(abs(service.cache.key.rate - 0.75) < 1e-6, "the cache key holds the rate")
        let wait = DispatchSemaphore(value: 0)
        service.speakLive("Hello.") { _ in wait.signal() }
        _ = wait.wait(timeout: .now() + 5)
        check(synth.keys.last?.voice == "v1" && synth.keys.last.map { abs($0.rate - 0.75) < 1e-6 } == true, "live speech uses the new voice and rate")
        let plain = SpeechService(cache: PhraseCache(root: root, key: key, synth: synth), live: synth)
        same(plain.configure(voice: "x", ratePercent: 100), false, "a service with no cache maker is not reconfigured")
        // Let the background builds finish before the temporary folder goes.
        Thread.sleep(forTimeInterval: 0.3)
    }

    do {
        let suite = "org.accessvocaster.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var current = "{\"output_uid\":\"\"}"
        var writes: [String] = []
        let hub = SettingsHub(read: { current }, write: { writes.append($0); current = "{\"output_uid\":\"old-uid\"}"; return 0 })
        defaults.set("old-uid", forKey: LegacyOutputKey.key)
        same(LegacyOutputKey.launchUID(storedSettings: nil, defaults: defaults), "old-uid", "with no core value the old key is used at launch")
        same(LegacyOutputKey.launchUID(storedSettings: "{\"output_uid\":\"new-uid\"}", defaults: defaults), "new-uid", "the core value wins")
        hub.reload()
        same(hub.settings.outputUID, "", "before the move the core has no output")
        LegacyOutputKey.migrate(defaults: defaults, hub: hub)
        same(writes, ["{\"output_uid\":\"old-uid\"}"], "the old value was copied into the core settings")
        same(defaults.string(forKey: LegacyOutputKey.key), nil, "the old key is deleted")
        LegacyOutputKey.migrate(defaults: defaults, hub: hub)
        same(writes.count, 1, "a second run does nothing")
        defaults.set("stale", forKey: LegacyOutputKey.key)
        LegacyOutputKey.migrate(defaults: defaults, hub: hub)
        same(writes.count, 1, "an existing core choice is not overwritten")
        same(defaults.string(forKey: LegacyOutputKey.key), nil, "the stale key is deleted too")
        // A refusal by the core keeps the old key for the next launch.
        let refusing = SettingsHub(read: { "{\"output_uid\":\"\"}" }, write: { _ in 3 })
        refusing.reload()
        defaults.set("keep-me", forKey: LegacyOutputKey.key)
        LegacyOutputKey.migrate(defaults: defaults, hub: refusing)
        same(defaults.string(forKey: LegacyOutputKey.key), "keep-me", "the old key stays when the core refuses the copy")
        let main = (try? String(contentsOfFile: "macos/Sources/main.swift", encoding: .utf8)) ?? ""
        check(!main.isEmpty && !main.contains("UserDefaults.standard.set") && !main.contains("UserDefaults.standard.removeObject"), "no code writes the output to preferences any more")
    }

    do {
        let reg = FakeRegistrar()
        var performed: [HotkeyAction] = []
        let center = HotkeyCenter(registrar: reg) { performed.append($0) }
        center.apply([nil, nil, nil])
        same(reg.registered.count, 0, "nothing is registered while all hotkeys are unset")
        let a = HotkeyCombo(code: 1, mods: HotkeyCombo.command | HotkeyCombo.shift)
        let c = HotkeyCombo(code: 6, mods: HotkeyCombo.control)
        center.apply([a, nil, c])
        same(Set(reg.registered.keys), [0, 2], "only the set hotkeys are registered")
        reg.handlers[2]?()
        same(performed, [.silence], "pressing a hotkey performs its action")
        center.setSuspended(true)
        same(reg.registered.count, 0, "while the recorder listens nothing is registered")
        center.setSuspended(false)
        same(reg.registered.count, 2, "they come back after")
        center.apply([nil, nil, c])
        same(Set(reg.registered.keys), [2], "clearing a hotkey unregisters it")
        var changes = 0
        center.onFailureChange = { changes += 1 }
        reg.refuse = [0]
        center.apply([a, nil, c])
        same(center.failed, [.speakStatus], "a hotkey the system refuses is marked failed")
        same(changes, 1, "the change is reported once")
        same(HotkeyText.unavailable, "Hotkey unavailable: used by another app", "the failure text is the design wording")
        let vo = HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.option)
        reg.refuse = []
        center.apply([vo, nil, nil])
        same(reg.registered.count, 0, "Control with Option is never registered")
        same(HotkeyAction.allCases.map { $0.label }, ["Speak status", "Reminder while muted, on or off", "Silence announcements for now"], "three actions only, none changes the device")
    }

    do {
        check(HotkeyCombo(code: 1, mods: 0).problem == .needsModifier, "a plain key is a single character shortcut")
        check(HotkeyCombo(code: 1, mods: HotkeyCombo.shift).problem == .needsModifier, "Shift alone is a capital letter")
        check(HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.option).problem == .screenReaderKeys, "Control and Option are VoiceOver")
        check(HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.option | HotkeyCombo.command).problem == .screenReaderKeys, "also with Command")
        check(HotkeyCombo(code: 1, mods: HotkeyCombo.option).problem == nil && HotkeyCombo(code: 1, mods: HotkeyCombo.control).problem == nil, "Control or Option alone with a key is allowed")
        let k = HotkeyCombo(code: 0, mods: HotkeyCombo.command)
        same(HotkeyCombo.decode(k.encoded), k, "key code zero survives the round trip")
        same(HotkeyCombo.decode(0), nil, "zero is unset")
        same(HotkeyText.words(nil), "none", "unset reads as none")
        same(HotkeyText.words(HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.shift | HotkeyCombo.command)), "Control Shift Command S", "the design example")
        same(HotkeyText.words(HotkeyCombo(code: 200, mods: HotkeyCombo.command)), "Command key 200", "an unknown key has words too")
        same(HotkeyText.menuCharacter(1), "s", "a letter shows in the menu")
        same(HotkeyText.menuCharacter(49), nil, "a named key does not")
    }

    do {
        same(LoginItemText.value(.off), "off", "login off"); same(LoginItemText.value(.on), "on", "login on")
        same(LoginItemText.value(.requiresApproval), "requires approval", "login needs approval")
        check(LoginItemText.help(.off) == nil && LoginItemText.help(.on) == nil, "no extra text for plain on or off")
        check(LoginItemText.help(.requiresApproval)?.contains("System Settings, choose General, then Login Items") == true, "the approval route is in text")
        check(LoginItemText.help(.unavailable) != nil, "unavailable says what to do")
        let source = (try? String(contentsOfFile: "macos/Sources/LoginItem.swift", encoding: .utf8)) ?? ""
        check(source.contains("SMAppService.mainApp"), "the login item uses SMAppService.mainApp")
    }

    do {
        var i = MenuInputs()
        i.outputs = [OutputDevice(uid: "u1", name: "Speakers", isBluetooth: false, isVocaster: false),
                     OutputDevice(uid: "u2", name: "Vocaster Two USB", isBluetooth: false, isVocaster: true)]
        i.status = status(.running, mute: [.muted, .live], selection: 0)
        let e = MenuSpec.entries(i)
        same(titles(e), ["Host muted. Guest live. Selected: Host.", "Speak status", "-", "Announcements", "Reminder while muted: off", "Output",
                         "Test announcement", "Clear and rebuild spoken phrases", "-", "Settings", "Reset all settings to defaults", "Help", "Welcome", "About AccessVocaster", "Quit AccessVocaster"], "menu order and words")
        if case .submenu(_, let announce) = e[3] {
            same(titles(announce), ["Tones on", "Speech on", "Silence announcements for now", "Mute and unmute", "Gain", "Microphone selection", "Enhance",
                                    "Phantom power", "Auto Gain (experimental)", "Connection", "Bluetooth", "Reminder events"], "Announcements submenu")
            check(!titles(announce).contains("Muted reminder") && !titles(announce).contains("Reminder while muted"), "no two controls share the name Muted reminder (finding 4)")
        } else { check(false, "the fourth entry is the Announcements submenu") }
        if case .submenu(_, let outs) = e[5] {
            same(titles(outs), ["No output (silent)", "Speakers", "Vocaster Two USB, warning: speech may be heard on calls or recordings"], "Output submenu")
            if case .action(_, _, _, let checked, _) = outs[0] { same(checked, true, "no output is the checked radio by default") }
        } else { check(false, "the sixth entry is the Output submenu") }
        if case .action(_, _, let enabled, _, _) = e[6] { same(enabled, false, "Test announcement is off with no running output") }
        if case .action(let a, _, let enabled, _, _) = e[7] { check(a == .rebuildPhrases && enabled, "the rebuild item is on when no build runs") }
        var preparing = i; preparing.preparingVoices = true
        if case .action(_, let t, let enabled, _, _) = MenuSpec.entries(preparing).first(where: { $0.title?.hasPrefix("Clear and rebuild") == true })! {
            check(!enabled && t.contains("unavailable while voices are being prepared"), "the rebuild item is off, and says why, while voices are prepared")
        }
        var on = i
        on.settings.reminderHost = true; on.settings.reminderSeconds = 45; on.outputRunning = true; on.chosenUID = "u1"
        let e2 = MenuSpec.entries(on)
        same(e2[4].title, "Reminder while muted: every 45 seconds", "the reminder item says its state in words")
        if case .action(_, _, let enabled, _, _) = e2[6] { same(enabled, true, "Test announcement is on with a running output") }
        var key = on
        key.settings.hotkeys[0] = HotkeyCombo(code: 1, mods: HotkeyCombo.command | HotkeyCombo.shift)
        if case .action(_, _, _, _, let shortcut) = MenuSpec.entries(key)[1] { same(shortcut, key.settings.hotkeys[0], "the Speak status shortcut is shown in the menu") }
        var failed = i
        failed.hotkeyProblems = [.speakStatus]
        check(titles(MenuSpec.entries(failed)).contains("Speak status: Hotkey unavailable: used by another app"), "a refused hotkey is a line of text in the menu")
        check(!titles(MenuSpec.entries(i)).contains(StatusText.welcomeProblem), "no welcome problem line when the welcome opened")
        var noWelcome = i; noWelcome.welcomeProblem = true
        check(titles(MenuSpec.entries(noWelcome)).contains("The welcome window could not open. Choose Welcome in this menu."), "a welcome window that could not open is a line of text in the menu")
        var notStarted = i; notStarted.started = false
        if case .action(_, let t, let enabled, _, _) = MenuSpec.entries(notStarted)[1] { check(t.contains("unavailable") && !enabled, "Speak status says why it cannot speak") }
        same(AnnounceKind.allCases.count, 9, "nine announcement switches")
        same(Set(AnnounceKind.allCases.map { $0.key }).count, 9, "each has its own settings key")
    }

    do {
        let (hub, b, _) = realHub("window1")
        let login = FakeLogin()
        var chosen: String?
        var picked: [String?] = []
        var recordingStates: [Bool] = []
        var actions = SettingsActions()
        let speakers = OutputDevice(uid: "u1", name: "Speakers", isBluetooth: false, isVocaster: false)
        let vocaster = OutputDevice(uid: "u2", name: "Vocaster Two USB", isBluetooth: false, isVocaster: true)
        actions.outputs = { [speakers, vocaster] }
        actions.chosenUID = { chosen }
        actions.chooseOutput = { picked.append($0?.uid); chosen = $0?.uid }
        actions.recordingChanged = { recordingStates.append($0) }
        actions.voices = [.systemDefault, VoiceChoice(id: "v1", title: "Daniel, en-GB")]
        let w = SettingsWindowController(hub: hub, actions: actions, loginItem: login)

        let labels = w.focusOrder.map { $0.accessibilityLabel() ?? "(no label)" }
        same(labels, [
            "Announcement output", "Play test announcement",
            "Voice", "Test voice", "Speech rate", "Speech volume", "Tone volume", "Play tones", "Speak announcements",
            "Mute and unmute", "Gain", "Host gain", "Guest gain", "Microphone selection", "Enhance", "Phantom power", "Auto Gain (experimental)",
            "Connection", "Bluetooth", "Reminder events",
            "Repeat a tone while muted", "Interval in seconds", "Interval in seconds, stepper", "Host", "Guest",
            "Speak status shortcut", "Clear Speak status shortcut", "Reminder while muted, on or off shortcut", "Clear Reminder while muted, on or off shortcut",
            "Silence announcements for now shortcut", "Clear Silence announcements for now shortcut",
            "Launch at login", "Open help", "Open privacy notice",
        ], "keyboard order is design.md section 5, and every control has a label")
        check(!labels.contains("(no label)"), "no control without a label")
        same(Set(labels).count, labels.count, "no two controls share a label")
        same(w.headings.map { $0.stringValue }, ["Output", "Voice and volume", "What to announce", "Muted reminder", "Keyboard shortcuts", "Startup", "About"], "seven groups, in order")
        check(w.headings.allSatisfy { $0.level == 2 && $0.accessibilityLabel() == $0.stringValue }, "each group heading is level 2 with its text as label")
        check(w.headings.allSatisfy { $0.accessibilityRoleDescription() == "heading" || $0.accessibilityRole()?.rawValue == "AXHeading" }, "each heading says it is a heading")
        check(w.window?.initialFirstResponder === w.titleHeading && w.titleHeading.acceptsFirstResponder, "focus starts on the window heading")
        check(w.titleHeading.nextKeyView === w.focusOrder.first && w.focusOrder.last?.nextKeyView === w.titleHeading, "the heading is the first stop of the loop, then the first control")
        check(w.control(id: "reminder_stepper") != nil && w.focusOrder.contains { $0 === w.control(id: "reminder_stepper") }, "the interval stepper is in the Tab loop")
        let rateSliderControl = w.control(id: "rate_percent") as! NSSlider
        check(rateSliderControl.accessibilityTitleUIElement() != nil, "a slider names its label as its title")
        check(w.statusText.isEmpty && !(w.window?.contentView?.subviews.isEmpty ?? true), "the status line starts empty")
        check(w.focusOrder[0].nextKeyView === w.focusOrder[1], "the key view loop follows the list")

        let popup = w.control(id: "output") as! NSPopUpButton
        check(popup.accessibilityHelp() == nil, "no warning with no output")
        same(popup.itemTitles, ["No output (silent)", "Speakers", "Vocaster Two USB, warning: speech may be heard on calls or recordings"], "output choices")
        check(!w.control(id: "test_announcement")!.isEnabled, "the test button is off with no output")
        popup.selectItem(at: 2); _ = popup.sendAction(popup.action, to: popup.target)
        same(picked, ["u2"], "choosing in the pop-up goes to the app")
        check(popup.accessibilityHelp()?.hasPrefix("Warning: announcements sent to the Vocaster output") == true, "the Vocaster warning is the pop-up's accessibility description")
        check(w.control(id: "test_announcement")!.isEnabled, "the test button is on with an output")
        chosen = "u1"; w.refresh()
        check(popup.accessibilityHelp() == nil, "the warning goes when another output is chosen")

        let tones = w.control(id: "tones") as! NSButton
        tones.state = .off; _ = tones.sendAction(tones.action, to: tones.target)
        check(!hub.settings.tones, "Play tones applies at once")
        let mute = w.control(id: "announce_mute") as! NSButton
        check(mute.state == .on, "Mute and unmute starts on")
        mute.state = .off; _ = mute.sendAction(mute.action, to: mute.target)
        check(!hub.settings.announceMute, "a per-event toggle applies at once")
        let gainGroup = w.control(id: "announce_gain_host")!.superview as? NSStackView
        same(gainGroup?.accessibilityLabel(), "Gain announcements", "Host gain and Guest gain sit in a group named Gain announcements")
        same(gainGroup?.accessibilityRole(), .group, "the gain group has the group role")
        check(gainGroup?.isAccessibilityElement() == true, "the gain group is an accessibility element, so its name is announced")
        let rate = w.control(id: "rate_percent") as! NSSlider
        same(rate.accessibilityValueDescription(), "100 percent", "the rate slider reads as a percentage")
        rate.integerValue = 150; _ = rate.sendAction(rate.action, to: rate.target)
        same(hub.settings.ratePercent, 150, "the rate slider applies at once"); same(rate.accessibilityValueDescription(), "150 percent", "and its words follow")
        check(rate.numberOfTickMarks == 31 && rate.allowsTickMarkValuesOnly, "the rate moves in steps of five from 50 to 200")
        let vol = w.control(id: "speech_volume") as! NSSlider
        check(vol.maxValue == 100 && vol.minValue == 0, "the volume sliders end at the cap")
        let interval = w.control(id: "reminder_seconds") as! NSTextField
        interval.stringValue = "4"; _ = interval.sendAction(interval.action, to: interval.target)
        same(hub.settings.reminderSeconds, 30, "an interval of 4 is refused")
        same(w.statusText, "The interval was not changed. Use a whole number from 5 to 120.", "and the window says why")
        interval.stringValue = "60"; _ = interval.sendAction(interval.action, to: interval.target)
        same(hub.settings.reminderSeconds, 60, "an interval of 60 applies")
        let rem = w.control(id: "reminder_on") as! NSButton
        rem.state = .on; _ = rem.sendAction(rem.action, to: rem.target)
        check(hub.settings.reminderHost && hub.settings.reminderGuest, "the reminder box turns on both microphones")

        let rec = w.recorder(for: .speakStatus)
        same(rec.accessibilityRoleDescription(), "shortcut recorder", "the recorder has its own role description")
        same(rec.accessibilityValue() as? String, "none", "an unset shortcut reads as none")
        same(rec.accessibilityLabel(), "Speak status shortcut", "the recorder is labelled with its action")
        check(rec.acceptsFirstResponder, "the recorder takes the keyboard")
        rec.handle(code: 1, flags: [])
        check(w.statusText.hasPrefix("Shortcut not set. Include Command, Control or Option"), "a plain key is explained in text")
        rec.handle(code: 1, flags: [.control, .option])
        same(w.statusText, "Shortcut not set. Control and Option together are the VoiceOver keys.", "the VoiceOver keys are explained in text")
        same(hub.settings.hotkeys[0], nil, "a refused combination sets nothing")
        rec.handle(code: 1, flags: [.control, .shift, .command])
        same(rec.accessibilityValue() as? String, "Control Shift Command S", "a recorded shortcut reads in words")
        same(hub.settings.hotkeys[0], HotkeyCombo(code: 1, mods: HotkeyCombo.control | HotkeyCombo.shift | HotkeyCombo.command), "and is stored")
        let rec2 = w.recorder(for: .reminder)
        rec2.handle(code: 1, flags: [.control, .shift, .command])
        same(w.statusText, "Shortcut not set. Another action already uses it.", "two actions cannot share a shortcut")
        rec.handle(code: 51, flags: [])
        same(rec.accessibilityValue() as? String, "none", "Delete clears the shortcut")
        rec.handle(code: 48, flags: [])
        same(hub.settings.hotkeys[0], nil, "Tab is never recorded")
        same(rec.accessibilityHelp(), "Press to record, Escape to cancel", "the recorder says how to use it")
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: code)!
        }
        _ = rec.becomeFirstResponder()
        check(!rec.performKeyEquivalent(with: key(48)) && !rec.performKeyEquivalent(with: key(48, .shift)), "Tab and Shift+Tab pass through while recording")
        check(!rec.performKeyEquivalent(with: key(0)), "a plain key is left to keyDown")
        check(rec.performKeyEquivalent(with: key(1, .command)), "a Command combination is taken")
        check(!rec.recording && hub.settings.hotkeys[0] != nil, "a capture records and then stops listening")
        rec.handle(code: 51, flags: [])
        let before = recordingStates.count
        rec.keyDown(with: key(36))
        check(rec.recording, "Return starts recording again")
        rec.handle(code: 53, flags: [])
        check(!rec.recording, "Escape stops it")
        rec.keyDown(with: key(49))
        check(rec.recording, "Space starts recording again, even with focus already here")
        w.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        check(!rec.recording && recordingStates.last == false, "losing key status stops recording and frees the hotkeys")
        rec.startRecording()
        w.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        check(!rec.recording, "closing the window stops recording")
        check(recordingStates.count > before, "each change of listening was reported")
        recordingStates = []
        _ = rec.becomeFirstResponder()
        same(rec.accessibilityValue() as? String, RecorderText.recording, "while recording the value says so")
        check(recordingStates == [true], "global hotkeys are switched off while the recorder listens")
        check(rec.accessibilityRoleDescription() == "shortcut recorder", "the role words stay")
        rec.handle(code: 53, flags: [])
        check(recordingStates == [true, false] && (rec.accessibilityValue() as? String) == "none", "Escape cancels recording")
        rec.unavailable = true
        check((rec.accessibilityValue() as? String) == "none, Hotkey unavailable: used by another app", "a refused hotkey says so in the field")

        let box = w.control(id: "launch_at_login") as! NSButton
        same(box.accessibilityValueDescription(), "off", "launch at login reads off")
        login.status = .unavailable; w.refreshLoginItem()
        same(box.state, .off, "unavailable means nothing is registered, so the box is off")
        check(w.control(id: "launch_at_login") === box, "refresh keeps the same box")
        login.status = .off; w.refreshLoginItem()
        box.state = .on; _ = box.sendAction(box.action, to: box.target)
        same(login.calls, [true], "ticking the box registers the login item")
        same(box.accessibilityValueDescription(), "on", "and the value follows the real status")
        login.status = .requiresApproval; w.refreshLoginItem()
        same(box.accessibilityValueDescription(), "requires approval", "the approval state is in the value")
        same(box.state, .on, "and the box is on, with no mixed state")
        check(!box.allowsMixedState && box.accessibilityHelp()?.isEmpty == false, "the approval route is the box's help text")
        login.status = .on; w.refreshLoginItem()
        login.fail = true
        box.state = .off; _ = box.sendAction(box.action, to: box.target)
        check(w.statusText.hasPrefix("Launch at login could not be changed."), "a failure is text in the window")
        check(login.calls == [true], "the login item is never touched unless the box is used")
        b.shutdown()
    }

    do {
        var chose = 0
        let w = InfoWindowController.welcome { chose += 1 }
        same(w.window?.title, "Welcome to AccessVocaster", "welcome title")
        same(w.buttons.map { $0.title }, ["Choose output", "Close"], "welcome buttons")
        same(w.buttons[0].keyEquivalent, "\r", "Choose output is the default button")
        same(w.buttons[1].keyEquivalent, "\u{1b}", "Escape presses Close")
        check(w.heading.level == 1, "the window title is the one level 1 heading")
        check(w.heading.takesFocus && w.window?.initialFirstResponder === w.heading, "focus starts on the heading")
        same(WindowText.welcomeParagraphs.count, 3, "three short paragraphs")
        check(WindowText.welcomeParagraphs[0].contains("It only reads the device. It never changes it."), "the reads-only wording")
        check(WindowText.welcomeParagraphs[2].contains("not made or endorsed by Focusrite"), "the independence statement")
        w.buttons[0].performClick(nil)
        same(chose, 1, "Choose output runs its action")
        var closed = 0
        let h = InfoWindowController.help()
        h.onClose = { closed += 1 }
        h.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        h.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        same(closed, 1, "closing Help runs the close action once, to give focus back")
        let help = WindowText.helpSections.map { $0.1 }.joined(separator: " ")
        check(help.contains("never changes a setting on the device"), "help: reads state, never changes a setting")
        check(help.contains("never says connected or paired") && help.contains("headphone level dials are not reported"), "help: Bluetooth and dial limits")
        check(help.contains("announces only the controls it has checked"), "help: untested firmware")
        check(help.contains("Control and Option together are refused"), "help: the VoiceOver keys")
        let about = WindowText.aboutBody(version: "0.1.0")
        check(about.contains("Created by Tim Dixon."), "about: the author name")
        check(about.contains("github.com/timdixon82/AccessVocaster"), "about: the project page text")
        same(WindowText.projectURL.absoluteString, "https://github.com/timdixon82/AccessVocaster", "about: the exact project URL")
        let ab = InfoWindowController.about(version: "0.1.0")
        same(ab.buttons.map { $0.title }, ["Open project page on GitHub", "Close"], "about buttons")
        check(ab.heading.level == 1 && ab.window?.initialFirstResponder === ab.heading, "about: heading first")
        let everything = WindowText.welcomeParagraphs + WindowText.privacyParagraphs + [help, WindowText.aboutBody(version: "0.1.0")]
        check(!everything.joined().contains("\u{2014}"), "no em dashes in the text")
    }

    do {
        // First run: the welcome once, then the test announcement and "Ready." after the first output.
        let (hub, b, _) = realHub("firstrun")
        var run = FirstRun()
        check(run.launch(hub: hub), "a first launch opens the welcome")
        check(hub.settings.welcomeSeen, "and stores the seen flag at once")
        check(!run.outputChosen(running: false), "an output that did not start plays no test")
        check(run.outputChosen(running: true), "the first output that runs plays the test announcement")
        check(!run.outputChosen(running: true), "a second choice does not")
        check(!run.announcementFinished(8, testID: 7), "another announcement does not trigger Ready")
        check(run.announcementFinished(7, testID: 7), "the test announcement finishing triggers Ready")
        check(!run.announcementFinished(7, testID: 7), "Ready plays once")
        var again = FirstRun()
        check(!again.launch(hub: hub), "a second launch opens no welcome")
        check(!again.outputChosen(running: true), "and plays no first-run test")
        b.shutdown()
    }

    do {
        // Fresh start: no settings folder at all, and empty preferences, shows the first run.
        let folder = tmp.appendingPathComponent("fresh-start", isDirectory: true)
        check(!FileManager.default.fileExists(atPath: folder.path), "the temporary settings folder is missing")
        let (hub, b, st) = realHub("fresh-start")
        let suite = UserDefaults(suiteName: "av-tests-\(UUID().uuidString)")!
        check(LegacyOutputKey.launchUID(storedSettings: st.load(), defaults: suite) == nil, "empty preferences give no old output")
        LegacyOutputKey.migrate(defaults: suite, hub: hub)
        check(!hub.settings.welcomeSeen, "neither the missing file nor the migration marks the welcome as seen")
        var run = FirstRun()
        check(run.launch(hub: hub), "a missing settings file shows the first run")
        b.shutdown()
        // A file that says the welcome was seen does not show it again, after a restart.
        let (hub2, b2, st2) = realHub("fresh-start")
        check(hub2.settings.welcomeSeen && st2.fileExists, "the seen flag was stored")
        var again = FirstRun()
        check(!again.launch(hub: hub2), "a stored seen flag shows no first run")
        b2.shutdown()
    }

    do {
        // Reset all settings: everything back to defaults, first run again, login item off.
        let (hub, b, st) = realHub("reset")
        var run = FirstRun()
        _ = run.launch(hub: hub)
        let combo = HotkeyCombo(code: 1, mods: HotkeyCombo.command).encoded
        check(hub.set(["speech": false, "tone_volume": 40, "rate_percent": 150, "output_uid": "some-uid", "voice": "v",
                       "announce_gain": false, "reminder_host": true, "hotkey_speak_status": Int(combo)]) == 0, "settings changed")
        let login = FakeLogin()
        login.status = .on
        let out = ResetSettings.perform(hub: hub, loginItem: login)
        same(out, ResetSettings.Outcome(settingsReset: true, loginItemError: nil), "the reset succeeds")
        same(hub.settings, AppSettings(), "every setting is at its default, the seen flag included")
        same(login.calls, [false], "launch at login is turned off")
        check(st.load()?.contains("\"welcome_seen\":false") == true && st.load()?.contains("\"output_uid\":\"\"") == true, "the file holds the defaults")
        let attributes = try? FileManager.default.attributesOfItem(atPath: st.file.path)
        same((attributes?[.posixPermissions] as? Int) ?? 0, 0o600, "the file is still private")
        check(((attributes?[.size] as? Int) ?? Int.max) <= SettingsStore.maxBytes, "and within the size cap")
        var second = FirstRun()
        check(second.launch(hub: hub), "the first run starts again after a reset")
        let off = FakeLogin()
        _ = ResetSettings.perform(hub: hub, loginItem: off)
        same(off.calls, [], "a login item that is off is left alone")
        let refusing = FakeLogin()
        refusing.status = .on
        refusing.fail = true
        same(ResetSettings.perform(hub: hub, loginItem: refusing).loginItemError, "Refused.", "a login item that cannot be turned off is reported")
        let broken = SettingsHub(read: { nil }, write: { _ in 3 })
        let untouched = FakeLogin()
        untouched.status = .on
        same(ResetSettings.perform(hub: broken, loginItem: untouched), ResetSettings.Outcome(settingsReset: false, loginItemError: nil), "a refusal changes nothing")
        same(untouched.calls, [], "and leaves the login item alone")
        check(MenuSpec.entries(MenuInputs(started: false)).contains { if case .action(.resetSettings, _, let e, _, _) = $0 { return !e } else { return false } }, "reset waits for the core to start")
        b.shutdown()
    }

// MARK: clear and rebuild spoken phrases

do {
    let root = tmp.appendingPathComponent("clear/phrases", isDirectory: true)
    let key = CacheKey(voice: "v", rate: 0.5, language: "en-GB", appVersion: "0.1.0")
    let synth = FakeSynth()
    let cache = PhraseCache(root: root, key: key, synth: synth)
    buildCache(cache, texts: ["Host live.", "Host muted."])
    let fm = FileManager.default
    let outside = tmp.appendingPathComponent("clear/outside.pcm")
    try? Data([1, 2]).write(to: outside)
    let target = tmp.appendingPathComponent("clear/target.pcm")
    try? Data([3, 4]).write(to: target)
    let link = cache.directory.appendingPathComponent("link.pcm")
    try? fm.createSymbolicLink(at: link, withDestinationURL: target)
    let note = cache.directory.appendingPathComponent("notes.txt")
    try? Data([5]).write(to: note)
    let sub = cache.directory.appendingPathComponent("inner", isDirectory: true)
    try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
    let innerFile = sub.appendingPathComponent("x.pcm")
    try? Data([6]).write(to: innerFile)
    same(cache.clear(), 2, "clear removes the two stored phrases")
    check(!cache.isReady("Host live.") && cache.samples(for: "Host live.") == nil, "the phrases are gone, also from memory")
    check(fm.fileExists(atPath: outside.path), "a file outside the cache folder is left alone")
    check(fm.fileExists(atPath: target.path), "the target of a symlink is left alone")
    check((try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil, "the symlink itself is left alone")
    check(fm.fileExists(atPath: note.path) && fm.fileExists(atPath: innerFile.path), "other files and folders in the cache folder stay")

    // A cache folder that is itself a link is not followed.
    let realDir = tmp.appendingPathComponent("clear/real", isDirectory: true)
    try? fm.createDirectory(at: realDir, withIntermediateDirectories: true)
    let victim = realDir.appendingPathComponent("v.pcm")
    try? Data([7]).write(to: victim)
    let root2 = tmp.appendingPathComponent("clear/phrases2", isDirectory: true)
    try? fm.createDirectory(at: root2, withIntermediateDirectories: true)
    let key2 = CacheKey(voice: "w", rate: 0.5, language: "en-GB", appVersion: "0.1.0")
    let linked = PhraseCache(root: root2, key: key2, synth: FakeSynth())
    try? fm.createSymbolicLink(at: linked.directory, withDestinationURL: realDir)
    same(linked.clear(), 0, "a cache folder that is a link is not followed")
    check(fm.fileExists(atPath: victim.path), "and what it points to is untouched")
}

do {
    let root = tmp.appendingPathComponent("clear2/phrases", isDirectory: true)
    let key = CacheKey(voice: "v", rate: 0.5, language: "en-GB", appVersion: "0.1.0")
    let synth = FakeSynth()
    let cache = PhraseCache(root: root, key: key, synth: synth)
    let service = SpeechService(cache: cache, live: FakeSynth())
    let first = DispatchSemaphore(value: 0)
    service.startBuilding { first.signal() }
    check(first.wait(timeout: .now() + 20) == .success, "the first build finishes")
    let before = synth.calls.count
    same(before, PhraseCatalog.texts.count, "the first build made every phrase")

    // A rebuild deletes and makes every phrase again, and says when it is done.
    let done = DispatchSemaphore(value: 0)
    var finishes = 0
    check(service.clearAndRebuild { finishes += 1; done.signal() }, "a rebuild starts when nothing is running")
    check(!service.clearAndRebuild { finishes += 1 }, "a second request while one runs does nothing")
    check(done.wait(timeout: .now() + 20) == .success, "the rebuild finishes")
    same(synth.calls.count - before, PhraseCatalog.texts.count, "every phrase is made again, once")
    same(finishes, 1, "the finish is reported once")
    check(cache.isReady("Host live."), "the phrases are back")

    // After it finishes, another rebuild is allowed.
    let again = DispatchSemaphore(value: 0)
    check(service.clearAndRebuild { again.signal() }, "a rebuild can start again after one finished")
    check(again.wait(timeout: .now() + 20) == .success, "and finishes")
    same(StatusText.phrasesRebuilt, "Spoken phrases rebuilt.", "the finish words")
}
}
