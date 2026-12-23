import AppKit
import AVFoundation

struct VoiceChoice: Equatable {
    var id: String
    var title: String

    static let systemDefault = VoiceChoice(id: "", title: "System default")

    /// The voices installed on this Mac, by name.
    static func installed() -> [VoiceChoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .map { VoiceChoice(id: $0.identifier, title: "\($0.name), \($0.language)") }
            .sorted { $0.title < $1.title }
        return [systemDefault] + voices
    }
}

/// What the Settings window asks of the app. The window never touches audio
/// or the device itself.
struct SettingsActions {
    var outputs: () -> [OutputDevice] = { [] }
    var chosenUID: () -> String? = { nil }
    var chooseOutput: (OutputDevice?) -> Void = { _ in }
    var testAnnouncement: () -> Void = {}
    var testVoice: () -> Void = {}
    var recordingChanged: (Bool) -> Void = { _ in }
    var hotkeyFailures: () -> Set<HotkeyAction> = { [] }
    var openHelp: () -> Void = {}
    var openPrivacy: () -> Void = {}
    var voices: [VoiceChoice] = [.systemDefault]
}

/// The words of the Settings window, in one table.
enum SettingsText {
    static let windowTitle = "AccessVocaster Settings"
    static let outputHeading = "Output"
    static let voiceHeading = "Voice and volume"
    static let announceHeading = "What to announce"
    static let reminderHeading = "Muted reminder"
    static let shortcutsHeading = "Keyboard shortcuts"
    static let startupHeading = "Startup"
    static let aboutHeading = "About"
    static let outputPopup = "Announcement output"
    static let silentNote = "Announcements are silent until you choose an output."
    static let vocasterWarning = "Warning: announcements sent to the Vocaster output may be heard by people on your call or in your recording."
    static let playTest = "Play test announcement"
    static let voicePopup = "Voice"
    static let testVoice = "Test voice"
    static let rate = "Speech rate"
    static let speechVolume = "Speech volume"
    static let toneVolume = "Tone volume"
    static let playTones = "Play tones"
    static let speakAnnouncements = "Speak announcements"
    static let gainGroup = "Gain announcements"
    static let hostGain = "Host gain"
    static let guestGain = "Guest gain"
    static let repeatTone = "Repeat a tone while muted"
    static let interval = "Interval in seconds"
    static let intervalStepper = "Interval in seconds, stepper"
    static let reminderMics = "Reminder for which microphones"
    static let intervalRefused = "The interval was not changed. Use a whole number from 5 to 120."
    static let clear = "Clear"
    static let openHelp = "Open help"
    static let openPrivacy = "Open privacy notice"

    static func percent(_ n: Int) -> String { "\(n) percent" }
}

/// One scrolling form, groups in the order of design.md section 5. Every
/// control has an explicit accessible label. Each change applies and persists
/// at once through the settings hub; there is no Save button.
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private let hub: SettingsHub
    private let actions: SettingsActions
    private let loginItem: LoginItem
    private var building = true

    /// The controls in keyboard order. The accessible label of each is what a
    /// test, and a screen reader, sees.
    private(set) var focusOrder: [NSView] = []
    private(set) var headings: [HeadingField] = []
    /// The window title. Focus starts here (design.md section 5), then the first control.
    private(set) var titleHeading: HeadingField!

    private let outputPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let silentNote = makeText(SettingsText.silentNote, secondary: true)
    private let vocasterNote = makeText(SettingsText.vocasterWarning)
    private var testButton: NSButton!
    private let voicePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let rateSlider = NSSlider(value: 100, minValue: 50, maxValue: 200, target: nil, action: nil)
    private let speechVolume = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let toneVolume = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private var checks: [String: NSButton] = [:]
    private let intervalField = NSTextField(string: "30")
    private let stepper = NSStepper()
    private var recorders: [ShortcutRecorder] = []
    private let loginCheck: NSButton
    private let loginHelp = makeText("", secondary: true)
    private let statusLine = makeText("", secondary: false)
    private let stack = NSStackView()

    init(hub: SettingsHub, actions: SettingsActions, loginItem: LoginItem, version: String = "0.1.0") {
        self.hub = hub
        self.actions = actions
        self.loginItem = loginItem
        loginCheck = NSButton(checkboxWithTitle: LoginItemText.label, target: nil, action: nil)
        let window = ClosableWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = SettingsText.windowTitle
        window.minSize = NSSize(width: 320, height: 300)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(version: version)
        hub.observe { [weak self] _ in self?.refresh() }
        refresh()
        building = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: building

    private func heading(_ text: String) -> HeadingField {
        let h = HeadingField(text, level: 2)
        headings.append(h)
        return h
    }

    private func add(_ view: NSView) { stack.addArrangedSubview(view) }

    private func focusable(_ control: NSControl, label: String, id: String, in order: Bool = true) {
        control.identifier = NSUserInterfaceItemIdentifier(id)
        control.setAccessibilityLabel(label)
        control.target = self
        control.action = #selector(changed(_:))
        if order { focusOrder.append(control) }
    }

    private func checkbox(_ title: String, id: String) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        focusable(b, label: title, id: id)
        checks[id] = b
        return b
    }

    private func slider(_ s: NSSlider, label: String, id: String, ticks: Int) {
        s.numberOfTickMarks = ticks
        s.allowsTickMarkValuesOnly = true
        s.isContinuous = false
        focusable(s, label: label, id: id)
    }

    private func build(version: String) {
        guard let window else { return }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = HeadingField(SettingsText.windowTitle, level: 1)
        title.takesFocus = true
        titleHeading = title
        add(title)

        // 1. Output. Focus order: pop-up, warning (static, in reading order), test button.
        add(heading(SettingsText.outputHeading))
        focusable(outputPopup, label: SettingsText.outputPopup, id: "output")
        add(outputPopup)
        add(silentNote)
        add(vocasterNote)
        testButton = NSButton(title: SettingsText.playTest, target: nil, action: nil)
        focusable(testButton, label: SettingsText.playTest, id: "test_announcement")
        add(testButton)

        // 2. Voice and volume.
        add(heading(SettingsText.voiceHeading))
        focusable(voicePopup, label: SettingsText.voicePopup, id: "voice")
        for v in actions.voices { voicePopup.addItem(withTitle: v.title) }
        add(voicePopup)
        let testVoice = NSButton(title: SettingsText.testVoice, target: nil, action: nil)
        focusable(testVoice, label: SettingsText.testVoice, id: "test_voice")
        add(testVoice)
        for (s, label, id, ticks) in [(rateSlider, SettingsText.rate, "rate_percent", 31),
                                      (speechVolume, SettingsText.speechVolume, "speech_volume", 21),
                                      (toneVolume, SettingsText.toneVolume, "tone_volume", 21)] {
            slider(s, label: label, id: id, ticks: ticks)
            let caption = makeText(label)
            // The slider's own title is this text; it is not read a second time.
            s.setAccessibilityTitleUIElement(caption)
            caption.setAccessibilityElement(false)
            add(caption)
            add(s)
        }
        add(checkbox(SettingsText.playTones, id: "tones"))
        add(checkbox(SettingsText.speakAnnouncements, id: "speech"))

        // 3. What to announce. Gain has two nested boxes in a named group.
        add(heading(SettingsText.announceHeading))
        for kind in AnnounceKind.allCases {
            add(checkbox(kind.title, id: kind.key))
            if kind == .gain {
                add(makeGroup(SettingsText.gainGroup, [checkbox(SettingsText.hostGain, id: "announce_gain_host"),
                                                       checkbox(SettingsText.guestGain, id: "announce_gain_guest")]))
            }
        }

        // 4. Muted reminder.
        add(heading(SettingsText.reminderHeading))
        add(checkbox(SettingsText.repeatTone, id: "reminder_on"))
        let intervalLabel = makeText(SettingsText.interval)
        intervalLabel.setAccessibilityElement(false)
        intervalField.setAccessibilityTitleUIElement(intervalLabel)
        add(intervalLabel)
        intervalField.delegate = self
        focusable(intervalField, label: SettingsText.interval, id: "reminder_seconds")
        stepper.minValue = 5
        stepper.maxValue = 120
        stepper.increment = 1
        stepper.valueWraps = false
        focusable(stepper, label: SettingsText.intervalStepper, id: "reminder_stepper")
        add(NSStackView(views: [intervalField, stepper]))
        add(makeGroup(SettingsText.reminderMics, [checkbox("Host", id: "reminder_host"), checkbox("Guest", id: "reminder_guest")]))

        // 5. Keyboard shortcuts. Unset by default.
        add(heading(SettingsText.shortcutsHeading))
        for action in HotkeyAction.allCases {
            add(makeText(action.label))
            let recorder = ShortcutRecorder(label: "\(action.label) shortcut")
            recorder.onCapture = { [weak self] combo in self?.record(combo, for: action) }
            recorder.onClear = { [weak self] in self?.clear(action, announce: false) }
            recorder.onProblem = { [weak self] message in self?.say(message) }
            recorder.onRecordingChanged = { [weak self] on in self?.actions.recordingChanged(on) }
            recorders.append(recorder)
            focusOrder.append(recorder)
            let clear = NSButton(title: SettingsText.clear, target: nil, action: nil)
            focusable(clear, label: "\(SettingsText.clear) \(action.label) shortcut", id: "clear_\(action.rawValue)")
            add(NSStackView(views: [recorder, clear]))
        }

        // 6. Startup. The check box value is the only statement of the state.
        add(heading(SettingsText.startupHeading))
        focusable(loginCheck, label: LoginItemText.label, id: "launch_at_login")
        loginCheck.allowsMixedState = false
        add(loginCheck)
        add(loginHelp)

        // 7. About.
        add(heading(SettingsText.aboutHeading))
        add(makeText(WindowText.aboutBody(version: version)))
        let help = NSButton(title: SettingsText.openHelp, target: nil, action: nil)
        focusable(help, label: SettingsText.openHelp, id: "open_help")
        add(help)
        let privacy = NSButton(title: SettingsText.openPrivacy, target: nil, action: nil)
        focusable(privacy, label: SettingsText.openPrivacy, id: "open_privacy")
        add(privacy)

        // The status line is last in reading order, and announced when it changes.
        // Empty, it is not an element at all.
        statusLine.setAccessibilityRole(.staticText)
        statusLine.setAccessibilityElement(false)
        add(statusLine)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        scroll.documentView = flipped
        window.contentView = scroll
        NSLayoutConstraint.activate([
            flipped.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            flipped.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            flipped.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            stack.topAnchor.constraint(equalTo: flipped.topAnchor),
            stack.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
        // The key view loop is exactly the list above, in design order.
        window.autorecalculatesKeyViewLoop = false
        // The title heading comes first, then the controls, and the loop closes on the title.
        let loop: [NSView] = [title] + focusOrder
        for (a, b) in zip(loop, loop.dropFirst()) { a.nextKeyView = b }
        loop.last?.nextKeyView = title
        window.initialFirstResponder = title
    }

    // MARK: showing what the settings say

    /// Bring every control in line with the settings and the outside state.
    func refresh() {
        let was = building
        building = true
        defer { building = was }
        let s = hub.settings
        let devices = actions.outputs()
        let chosen = actions.chosenUID()
        outputPopup.removeAllItems()
        outputPopup.addItem(withTitle: MenuSpec.noOutputTitle)
        for d in devices { outputPopup.addItem(withTitle: StatusText.outputItemTitle(d)) }
        let index = chosen.flatMap { uid in devices.firstIndex { $0.uid == uid } }.map { $0 + 1 } ?? 0
        outputPopup.selectItem(at: index)
        let vocaster = chosen != nil && devices.first { $0.uid == chosen }?.isVocaster == true
        silentNote.isHidden = chosen != nil
        vocasterNote.isHidden = !vocaster
        // The warning is also the pop-up's accessibility description.
        outputPopup.setAccessibilityHelp(vocaster ? SettingsText.vocasterWarning : nil)
        testButton.isEnabled = chosen != nil

        voicePopup.selectItem(at: actions.voices.firstIndex { $0.id == s.voice } ?? 0)
        setSlider(rateSlider, s.ratePercent)
        setSlider(speechVolume, s.speechVolume)
        setSlider(toneVolume, s.toneVolume)
        for (id, value) in [("tones", s.tones), ("speech", s.speech), ("announce_gain_host", s.announceGainHost),
                            ("announce_gain_guest", s.announceGainGuest), ("reminder_on", s.reminderOn),
                            ("reminder_host", s.reminderHost), ("reminder_guest", s.reminderGuest)] {
            checks[id]?.state = value ? .on : .off
        }
        for kind in AnnounceKind.allCases { checks[kind.key]?.state = kind.isOn(s) ? .on : .off }
        intervalField.stringValue = "\(s.reminderSeconds)"
        stepper.integerValue = s.reminderSeconds
        let failures = actions.hotkeyFailures()
        for action in HotkeyAction.allCases {
            recorders[action.rawValue].combo = s.hotkeys[action.rawValue]
            recorders[action.rawValue].unavailable = failures.contains(action)
        }
        if !failures.isEmpty, statusLine.stringValue.isEmpty { setStatusLine(HotkeyText.unavailable, announce: false) }
        if failures.isEmpty, statusLine.stringValue == HotkeyText.unavailable { setStatusLine("", announce: false) }
        refreshLoginItem()
    }

    private func setSlider(_ slider: NSSlider, _ value: Int) {
        slider.integerValue = value
        slider.setAccessibilityValueDescription(SettingsText.percent(value))
    }

    func refreshLoginItem() {
        let status = loginItem.status
        // Only a registered item is on (including requires approval); unavailable means nothing is registered.
        loginCheck.state = status == .on || status == .requiresApproval ? .on : .off
        loginCheck.setAccessibilityValueDescription(LoginItemText.value(status))
        let help = LoginItemText.help(status)
        loginCheck.setAccessibilityHelp(help)
        loginHelp.stringValue = help ?? ""
        loginHelp.setAccessibilityLabel(help)
        loginHelp.setAccessibilityElement(false) // the check box already speaks the help
        loginHelp.isHidden = help == nil
    }

    // MARK: status line

    private func setStatusLine(_ text: String, announce: Bool) {
        statusLine.stringValue = text
        statusLine.setAccessibilityLabel(text)
        statusLine.setAccessibilityElement(!text.isEmpty)
        guard announce, !text.isEmpty else { return }
        NSAccessibility.post(element: window ?? statusLine, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// Text shown in the window and announced without moving focus (4.1.3).
    func say(_ text: String) { setStatusLine(text, announce: true) }

    var statusText: String { statusLine.stringValue }

    // MARK: changes

    @objc private func changed(_ sender: NSControl) {
        guard !building, let id = sender.identifier?.rawValue else { return }
        let on = (sender as? NSButton)?.state == .on
        var code: Int32 = 0
        switch id {
        case "output":
            let i = outputPopup.indexOfSelectedItem
            let devices = actions.outputs()
            actions.chooseOutput(i > 0 && i - 1 < devices.count ? devices[i - 1] : nil)
            refresh()
            return
        case "test_announcement": actions.testAnnouncement(); return
        case "test_voice": actions.testVoice(); return
        case "voice":
            let i = voicePopup.indexOfSelectedItem
            code = hub.set("voice", actions.voices.indices.contains(i) ? actions.voices[i].id : "")
        case "rate_percent", "speech_volume", "tone_volume":
            let v = (sender as? NSSlider)?.integerValue ?? 0
            code = hub.set(id, v)
        case "reminder_on":
            code = hub.set(["reminder_host": on, "reminder_guest": on])
        case "reminder_seconds", "reminder_stepper":
            let value = id == "reminder_stepper" ? stepper.integerValue : Int(intervalField.stringValue.trimmingCharacters(in: .whitespaces)) ?? -1
            code = hub.set("reminder_seconds", value)
            if code != 0 { say(SettingsText.intervalRefused) }
        case "launch_at_login": changeLoginItem(on: on); return
        case "open_help": actions.openHelp(); return
        case "open_privacy": actions.openPrivacy(); return
        case let clear where clear.hasPrefix("clear_"):
            if let n = Int(clear.dropFirst(6)), let action = HotkeyAction(rawValue: n) { self.clear(action) }
            return
        default:
            code = hub.set(id, on)
        }
        if code != 0 { hub.reload() }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === intervalField else { return }
        changed(intervalField)
    }

    private func changeLoginItem(on: Bool) {
        do { try loginItem.setEnabled(on) } catch { say(LoginItemText.failure(error.localizedDescription)) }
        refreshLoginItem()
    }

    private func record(_ combo: HotkeyCombo, for action: HotkeyAction) {
        let others = hub.settings.hotkeys.enumerated().filter { $0.offset != action.rawValue }.compactMap { $0.element }
        if others.contains(combo) { say(RecorderText.conflict); return }
        if hub.set(action.key, combo.encoded) != 0 { say(RecorderText.refused); return }
        // The recorder's own value change is spoken; the line shows the same in text.
        setStatusLine("\(action.label) shortcut set to \(HotkeyText.words(combo)).", announce: false)
    }

    /// From the Clear button the line is announced. From the recorder its own
    /// value change is spoken, so the line is text only.
    private func clear(_ action: HotkeyAction, announce: Bool = true) {
        guard hub.set(action.key, 0) == 0 else { return }
        setStatusLine("\(action.label) shortcut cleared.", announce: announce)
    }

    // MARK: window events

    /// Listening must never outlive the window or its key status, or the
    /// global hotkeys stay switched off.
    func windowDidResignKey(_ notification: Notification) { recorders.forEach { $0.stopRecording() } }
    func windowWillClose(_ notification: Notification) { recorders.forEach { $0.stopRecording() } }

    /// After Help or Privacy closes, focus returns to the button that opened it.
    func returnFocus(toID id: String) {
        window?.makeKeyAndOrderFront(nil)
        if let control = control(id: id) { window?.makeFirstResponder(control) }
    }

    /// "Choose output" in the welcome window lands here.
    func focusOutput() { window?.makeFirstResponder(outputPopup) }

    func recorder(for action: HotkeyAction) -> ShortcutRecorder { recorders[action.rawValue] }
    func control(id: String) -> NSControl? { focusOrder.compactMap { $0 as? NSControl }.first { $0.identifier?.rawValue == id } }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
