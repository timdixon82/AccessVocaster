import AppKit

/// Menu bar app: shows the core's status and speaks nothing yet.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, AnnouncementSink {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var status = CoreStatus.startup
    private var problems: [Problem] = []
    private var started = false
    private var bridge: CoreBridge?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem.menu = menu
        menu.delegate = self
        let bridge = CoreBridge(store: SettingsStore.standard(), sink: self)
        bridge.onStatus = { [weak self] in self?.apply($0) }
        bridge.onProblems = { [weak self] in self?.problems = $0; self?.rebuildMenu() }
        self.bridge = bridge
        do {
            try bridge.start()
            started = true
        } catch {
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
    }

    /// No sound and no menu line in this step: the status line is the text.
    func show(_ announcement: AnnouncementInfo) {}

    private func apply(_ new: CoreStatus) {
        status = new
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
        let speak = NSMenuItem(title: StatusText.speakStatusItemTitle(started: started), action: #selector(speakStatus), keyEquivalent: "")
        speak.target = self
        speak.isEnabled = started
        menu.addItem(speak)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: StatusText.quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func speakStatus() { bridge?.requestStatusSpeech() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
