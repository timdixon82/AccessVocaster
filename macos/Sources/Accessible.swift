import AppKit

/// A heading in a window. macOS 26 has a heading role and level; before that
/// the role is static text with the role description "heading". The text is
/// the accessible label either way. Level 1 for the window title, 2 for each group.
final class HeadingField: NSTextField {
    private(set) var level = 2
    /// The window title takes keyboard focus, so a window can start on its heading.
    var takesFocus = false
    override var acceptsFirstResponder: Bool { takesFocus }

    convenience init(_ text: String, level: Int = 2) {
        self.init(labelWithString: text)
        self.level = level
        font = .systemFont(ofSize: level == 1 ? NSFont.systemFontSize * 1.6 : NSFont.systemFontSize * 1.25, weight: .bold)
        setAccessibilityLabel(text)
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        if #available(macOS 26.0, *) { return NSAccessibility.Role(rawValue: "AXHeading") }
        return .staticText
    }

    override func accessibilityRoleDescription() -> String? {
        if #available(macOS 26.0, *) { return nil }
        return "heading"
    }

    // shortcut: the SDK has no protocol method for the heading level, so the
    // legacy attribute override is the only route. Replace when AppKit adds one.
    @available(macOS, deprecated: 10.10, message: "no replacement for the heading level in the SDK")
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute.rawValue == "AXHeadingLevel" { return level }
        return super.accessibilityAttributeValue(attribute)
    }
}

/// Plain text that wraps and scales with the system text size.
func makeText(_ text: String, secondary: Bool = false) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.isSelectable = true
    field.textColor = secondary ? .secondaryLabelColor : .labelColor
    field.setAccessibilityLabel(text)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

/// A named group of controls, for a screen reader to announce on entry.
func makeGroup(_ label: String, _ views: [NSView]) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 0)
    stack.setAccessibilityElement(true)
    stack.setAccessibilityRole(.group)
    stack.setAccessibilityLabel(label)
    return stack
}

/// What the recorder shows and says. All in words.
enum RecorderText {
    static let roleDescription = "shortcut recorder"
    static let help = "Press to record, Escape to cancel"
    static let recording = "recording"
    static let needsModifier = "Shortcut not set. Include Command, Control or Option, so it is not a single key."
    static let screenReaderKeys = "Shortcut not set. Control and Option together are the VoiceOver keys."
    static let conflict = "Shortcut not set. Another action already uses it."
    static let refused = "Shortcut not set. The settings refused it."

    static func value(_ combo: HotkeyCombo?, unavailable: Bool, recording: Bool) -> String {
        if recording { return RecorderText.recording }
        let words = HotkeyText.words(combo)
        return unavailable ? "\(words), \(HotkeyText.unavailable)" : words
    }

    static func message(for problem: HotkeyCombo.Problem) -> String {
        problem == .needsModifier ? needsModifier : screenReaderKeys
    }
}

/// A shortcut recorder: focus it and press the combination. It has its own
/// role description and a value in words ("none" when unset). Global hotkeys
/// are switched off while it listens, so the key reaches the recorder.
final class ShortcutRecorder: NSView {
    var combo: HotkeyCombo? { didSet { refreshAccessibility() } }
    var unavailable = false { didSet { refreshAccessibility() } }
    var onCapture: ((HotkeyCombo) -> Void)?
    var onClear: (() -> Void)?
    var onProblem: ((String) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?
    private(set) var recording = false { didSet { refreshAccessibility(); needsDisplay = true } }
    private let name: String
    private var spoken = ""
    private let text = NSTextField(labelWithString: "")

    init(label: String) {
        name = label
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setAccessibilityElement(false)
        addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityHelp(RecorderText.help)
        spoken = valueWords
        text.stringValue = spoken
        setAccessibilityRoleDescription(RecorderText.roleDescription)
        setAccessibilityValue(spoken)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var valueWords: String { RecorderText.value(combo, unavailable: unavailable, recording: recording) }

    private func refreshAccessibility() {
        let words = valueWords
        text.stringValue = words
        // Only a change of the words is posted, so a refresh says nothing.
        guard words != spoken else { return }
        spoken = words
        setAccessibilityValue(words)
        // No post while focus arrives or leaves: the focus announcement already speaks the value.
        guard !focusMoving else { return }
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func updateLayer() {
        layer?.borderColor = (recording ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        layer?.borderWidth = recording ? 3 : 1
    }
    override var wantsUpdateLayer: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    private var focusMoving = false

    override func becomeFirstResponder() -> Bool {
        focusMoving = true
        defer { focusMoving = false }
        startRecording()
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusMoving = true
        defer { focusMoving = false }
        stopRecording()
        return true
    }

    /// Start listening. Focus may already be here (after Escape), so this
    /// does not wait for the field to become first responder.
    func startRecording() {
        guard !recording else { return }
        recording = true
        onRecordingChanged?(true)
    }

    /// Press from a screen reader: focus the field and listen.
    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        startRecording()
        return true
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    func stopRecording() {
        guard recording else { return }
        recording = false
        onRecordingChanged?(false)
    }

    static func mods(from flags: NSEvent.ModifierFlags) -> UInt8 {
        var mods: UInt8 = 0
        if flags.contains(.command) { mods |= HotkeyCombo.command }
        if flags.contains(.shift) { mods |= HotkeyCombo.shift }
        if flags.contains(.control) { mods |= HotkeyCombo.control }
        if flags.contains(.option) { mods |= HotkeyCombo.option }
        return mods
    }

    /// Combinations with Command, Control or Option arrive here first, before
    /// the menu or the window can use them. Tab always passes through, and
    /// plain keys fall to keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown, event.keyCode != 48 else { return false }
        let mods = ShortcutRecorder.mods(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        guard mods & (HotkeyCombo.command | HotkeyCombo.control | HotkeyCombo.option) != 0 else { return false }
        handle(code: event.keyCode, flags: event.modifierFlags)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else {
            // Return and Space listen again after Escape or a capture.
            if ShortcutRecorder.startKeys.contains(event.keyCode),
               event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty { startRecording() } else { super.keyDown(with: event) }
            return
        }
        handle(code: event.keyCode, flags: event.modifierFlags, event: event)
    }

    /// Return, keypad Enter and Space.
    static let startKeys: Set<UInt16> = [36, 76, 49]

    /// The decision for one key press. Separate from the event so tests can call it.
    func handle(code: UInt16, flags: NSEvent.ModifierFlags, event: NSEvent? = nil) {
        let mods = ShortcutRecorder.mods(from: flags.intersection(.deviceIndependentFlagsMask))
        switch (code, mods) {
        case (48, _):
            // Tab and Shift+Tab move on. They are never recorded.
            if let event { super.keyDown(with: event) }
        case (53, 0):
            stopRecording()
        case (51, 0), (117, 0):
            onClear?()
        default:
            let candidate = HotkeyCombo(code: code, mods: mods)
            if let problem = candidate.problem { onProblem?(RecorderText.message(for: problem)); return }
            onCapture?(candidate)
            stopRecording()
        }
    }
}

/// A window that Escape and Command+W close (design.md section 5), also
/// when the app has no menu bar of its own on screen.
final class ClosableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w", !(firstResponder is ShortcutRecorder && (firstResponder as? ShortcutRecorder)?.recording == true) {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
