import AppKit

/// The words of the welcome, help, about and privacy windows. Plain
/// language, short sentences (design.md section 8, requirements).
enum WindowText {
    static let welcomeTitle = "Welcome to AccessVocaster"
    static let welcomeParagraphs = [
        "AccessVocaster tells you what your Vocaster Two just did, by speech and tones. It only reads the device. It never changes it.",
        "To start, choose where announcements play. Pick headphones or speakers, not the Vocaster output, so callers do not hear them.",
        "The app is independent and is not made or endorsed by Focusrite.",
    ]
    static let chooseOutput = "Choose output"
    static let close = "Close"

    static let helpTitle = "AccessVocaster Help"
    static let helpSections: [(String, String)] = [
        ("What it does", "AccessVocaster reads the state of a Focusrite Vocaster Two and tells you about it by a short tone and a spoken phrase. It reads state and never changes a setting on the device. No shortcut or button in this app can mute the microphone or change gain."),
        ("Choosing an output", "Nothing plays until you choose an output in Settings. Choose headphones or speakers. If you choose the Vocaster's own output, people on your call or in your recording may hear the announcements, so the app asks you to confirm. If the output you chose is unplugged, the app stays silent and never plays on another output. You can also choose the output your screen reader uses."),
        ("Keyboard shortcuts", "No global shortcut is set until you record one in Settings, in the Keyboard shortcuts group. Focus a shortcut field and press the combination you want. It must include Command, Control or Option. Control and Option together are refused because they are the VoiceOver keys. Escape cancels. Every action is also in the menu. Global shortcuts need no extra Mac permission."),
        ("Launch at login", "Launch at login is off until you turn it on in Settings. If macOS asks for approval, open System Settings, choose General, then Login Items, and allow AccessVocaster."),
        ("Untested firmware", "The app is tested with a list of Vocaster firmware versions. If your device runs another version, the app says so once, naming the version, and then announces only the controls it has checked. It does not stop working."),
        ("Honest limits", "The headphone level dials are not reported by the device, so the app cannot announce them. Bluetooth power and volume are read, but a connection to a phone cannot be detected, so the app never says connected or paired. The mixer level and the software mute are different controls from the physical dials. The delay target of 100 milliseconds applies to the tone and to saved phrases on wired and built-in outputs. Bluetooth outputs add a delay that cannot be removed. Gain is announced 180 milliseconds after the dial stops turning. Speech made live is slower than saved speech, and the delay depends on your Mac and your voice."),
        ("Where things are stored", "Settings are one file in your Application Support folder. Saved speech is in your Caches folder. No audio ships with the app, and nothing is sent over the network."),
    ]

    static let privacyTitle = "AccessVocaster Privacy Notice"
    static let privacyParagraphs = [
        "AccessVocaster does not use the network. It has no update check, no analytics and no crash upload.",
        "It stores your settings, including the identifier of the output you chose, in one file in your Application Support folder. A Bluetooth output identifier can contain the device address. The file stays on this Mac.",
        "It stores speech it makes for you in your Caches folder. The speech holds only the fixed phrases of the app.",
        "To remove everything: quit the app, turn off Launch at login, delete the app, delete the AccessVocaster folder in Application Support and the org.accessvocaster.app folder in Caches.",
    ]

    static func aboutBody(version: String) -> String {
        "AccessVocaster \(version), for macOS 13 or later. \(architecture). AccessVocaster is independent and is not made or endorsed by Focusrite. It reads state and never changes a setting on the device.\n\(authorLine)\nProject page: \(projectDisplay)\n\(linkNote)"
    }

    static let authorLine = "Created by Tim Dixon."
    static let projectDisplay = "github.com/timdixon82/AccessVocaster"
    static let projectURL = URL(string: "https://github.com/timdixon82/AccessVocaster")!
    static let openProject = "Open project page on GitHub"
    static let linkNote = "The app itself never connects to the network. The button only asks your browser to open the page when you choose it."

    static let architecture = "Built for Apple silicon only"

    static let aboutTitle = "About AccessVocaster"
}

/// A plain window of headings, paragraphs and buttons. The heading is first,
/// focus lands on the default button or Close, and Escape closes.
final class InfoWindowController: NSWindowController, NSWindowDelegate {
    struct Button {
        var title: String
        var isDefault = false
        var action: () -> Void
    }

    private(set) var heading: HeadingField!
    private(set) var buttons: [NSButton] = []
    private var handlers: [() -> Void] = []
    /// Runs when the window closes, so the caller can put focus back where it was.
    var onClose: (() -> Void)?

    init(title: String, sections: [(String?, String)], buttons specs: [Button]) {
        let window = ClosableWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = title
        window.minSize = NSSize(width: 320, height: 240)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        heading = HeadingField(title, level: 1)
        heading.takesFocus = true
        stack.addArrangedSubview(heading)
        for (head, body) in sections {
            if let head { stack.addArrangedSubview(HeadingField(head, level: 2)) }
            stack.addArrangedSubview(makeText(body))
        }
        for (i, spec) in specs.enumerated() {
            let b = NSButton(title: spec.title, target: self, action: #selector(pressed(_:)))
            b.tag = i
            b.setAccessibilityLabel(spec.title)
            if spec.isDefault { b.keyEquivalent = "\r" }
            handlers.append(spec.action)
            buttons.append(b)
            stack.addArrangedSubview(b)
        }
        // Escape presses Close.
        buttons.first { $0.title == WindowText.close }?.keyEquivalent = "\u{1b}"

        let flipped = FlippedContent()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(stack)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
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
        window.initialFirstResponder = heading
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        let handler = onClose
        onClose = nil
        handler?()
    }

    @objc private func pressed(_ sender: NSButton) {
        let handler = handlers[sender.tag]
        handler()
    }

    static func welcome(chooseOutput: @escaping () -> Void) -> InfoWindowController {
        var controller: InfoWindowController?
        let c = InfoWindowController(
            title: WindowText.welcomeTitle,
            sections: WindowText.welcomeParagraphs.map { (nil, $0) },
            buttons: [
                Button(title: WindowText.chooseOutput, isDefault: true) { controller?.close(); chooseOutput() },
                Button(title: WindowText.close) { controller?.close() },
            ])
        controller = c
        return c
    }

    static func help() -> InfoWindowController {
        var controller: InfoWindowController?
        let c = InfoWindowController(title: WindowText.helpTitle, sections: WindowText.helpSections.map { ($0.0, $0.1) },
                                     buttons: [Button(title: WindowText.close) { controller?.close() }])
        controller = c
        return c
    }

    static func privacy() -> InfoWindowController {
        var controller: InfoWindowController?
        let c = InfoWindowController(title: WindowText.privacyTitle, sections: WindowText.privacyParagraphs.map { (nil, $0) },
                                     buttons: [Button(title: WindowText.close) { controller?.close() }])
        controller = c
        return c
    }

    static func about(version: String) -> InfoWindowController {
        var controller: InfoWindowController?
        let c = InfoWindowController(title: WindowText.aboutTitle, sections: [(nil, WindowText.aboutBody(version: version))],
                                     buttons: [Button(title: WindowText.openProject) { NSWorkspace.shared.open(WindowText.projectURL) },
                                               Button(title: WindowText.close) { controller?.close() }])
        controller = c
        return c
    }
}

private final class FlippedContent: NSView {
    override var isFlipped: Bool { true }
}
