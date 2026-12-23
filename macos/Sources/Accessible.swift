import AppKit

/// A heading in a window. macOS 26 has a heading role and level; before that
/// the role is static text with the role description "heading". The text is
/// the accessible label either way. Level 1 for the window title, 2 for each group.
final class HeadingField: NSTextField {
    private(set) var level = 2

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
    stack.setAccessibilityRole(.group)
    stack.setAccessibilityLabel(label)
    return stack
}

/// What the recorder shows and says. All in words.
enum RecorderText {
    static let roleDescription = "shortcut recorder"
    static let recording = "recording, press a shortcut with Command, Control or Option, or Escape to cancel"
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
        refreshAccessibility()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var valueWords: String { RecorderText.value(combo, unavailable: unavailable, recording: recording) }

    private func refreshAccessibility() {
        let words = valueWords
        text.stringValue = words
        setAccessibilityRoleDescription(RecorderText.roleDescription)
        setAccessibilityValue(words)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func updateLayer() {
        layer?.borderColor = (recording ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        layer?.borderWidth = recording ? 3 : 1
    }
    override var wantsUpdateLayer: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        recording = true
        onRecordingChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return true
    }

    /// Press from a screen reader: focus the field, which starts recording.
    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        return true
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    private func stopRecording() {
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

    /// Command combinations arrive here first, before the menu or the window can use them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown else { return false }
        handle(code: event.keyCode, flags: event.modifierFlags)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        handle(code: event.keyCode, flags: event.modifierFlags, event: event)
    }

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
