import Foundation

/// One announcement event the user can switch on or off. The title is the
/// same words in the menu and in Settings, so a screen reader user meets one name.
enum AnnounceKind: CaseIterable {
    case mute, gain, selection, enhance, phantom, autoGain, connection, bluetooth, reminderEvents

    var title: String {
        switch self {
        case .mute: return "Mute and unmute"
        case .gain: return "Gain"
        case .selection: return "Microphone selection"
        case .enhance: return "Enhance"
        case .phantom: return "Phantom power"
        case .autoGain: return "Auto Gain (experimental)"
        case .connection: return "Connection"
        case .bluetooth: return "Bluetooth"
        // design.md section 2 and screen-reader-sim finding 4: not "Muted reminder".
        case .reminderEvents: return "Reminder events"
        }
    }

    /// The settings key in the core.
    var key: String {
        switch self {
        case .mute: return "announce_mute"
        case .gain: return "announce_gain"
        case .selection: return "announce_selection"
        case .enhance: return "announce_enhance"
        case .phantom: return "announce_phantom"
        case .autoGain: return "announce_autogain"
        case .connection: return "announce_connection"
        case .bluetooth: return "announce_bluetooth"
        case .reminderEvents: return "announce_reminder"
        }
    }

    func isOn(_ s: AppSettings) -> Bool {
        switch self {
        case .mute: return s.announceMute
        case .gain: return s.announceGain
        case .selection: return s.announceSelection
        case .enhance: return s.announceEnhance
        case .phantom: return s.announcePhantom
        case .autoGain: return s.announceAutoGain
        case .connection: return s.announceConnection
        case .bluetooth: return s.announceBluetooth
        case .reminderEvents: return s.announceReminder
        }
    }
}

enum MenuAction: Equatable {
    case speakStatus, toggleSilence, toggleTones, toggleSpeech
    case announce(AnnounceKind)
    case toggleReminder
    /// nil is "No output".
    case chooseOutput(String?)
    case testAnnouncement, rebuildPhrases, openSettings, resetSettings, openHelp, openWelcome, openAbout, quit
}

indirect enum MenuEntry {
    /// Disabled text, read by VoiceOver as a real item.
    case line(String)
    case action(MenuAction, title: String, enabled: Bool, checked: Bool?, shortcut: HotkeyCombo?)
    case separator
    case submenu(String, [MenuEntry])

    var title: String? {
        switch self {
        case .line(let t): return t
        case .action(_, let t, _, _, _): return t
        case .submenu(let t, _): return t
        case .separator: return nil
        }
    }
}

struct MenuInputs {
    var status: CoreStatus = .startup
    var problems: [Problem] = []
    var audioProblem: String?
    var welcomeProblem = false
    var preparingVoices = false
    var started = true
    var outputRunning = false
    var settings = AppSettings()
    var outputs: [OutputDevice] = []
    var chosenUID: String?
    var silenced = false
    var hotkeyProblems: [HotkeyAction] = []
}

/// The menu, top to bottom, exactly as design.md section 2 lists it.
/// AppKit only turns this list into menu items, so the order and the words are tested as text.
enum MenuSpec {
    static let settingsTitle = "Settings"
    static let helpTitle = "Help"
    static let welcomeTitle = "Welcome"
    static let aboutTitle = "About AccessVocaster"
    static let announcementsTitle = "Announcements"
    static let tonesTitle = "Tones on"
    static let speechTitle = "Speech on"
    static let silenceTitle = "Silence announcements for now"
    static let noOutputTitle = "No output (silent)"
    static let rebuildTitle = "Clear and rebuild spoken phrases"
    static let rebuildBusyTitle = "Clear and rebuild spoken phrases: unavailable while voices are being prepared"

    static func reminderTitle(_ s: AppSettings) -> String {
        s.reminderOn ? "Reminder while muted: every \(s.reminderSeconds) seconds" : "Reminder while muted: off"
    }

    static func entries(_ i: MenuInputs) -> [MenuEntry] {
        var out: [MenuEntry] = [.line(StatusText.statusLine(i.status))]
        if let firmware = StatusText.firmwareLine(i.status) { out.append(.line(firmware)) }
        for problem in i.problems { out.append(.line(StatusText.problemLine(problem))) }
        if let audio = i.audioProblem { out.append(.line(audio)) }
        if i.welcomeProblem { out.append(.line(StatusText.welcomeProblem)) }
        if i.preparingVoices { out.append(.line(StatusText.preparingVoices)) }
        for action in i.hotkeyProblems { out.append(.line("\(action.label): \(HotkeyText.unavailable)")) }
        out.append(.action(.speakStatus, title: StatusText.speakStatusItemTitle(started: i.started), enabled: i.started,
                           checked: nil, shortcut: i.settings.hotkeys[HotkeyAction.speakStatus.rawValue]))
        out.append(.separator)

        var announce: [MenuEntry] = [
            .action(.toggleTones, title: tonesTitle, enabled: true, checked: i.settings.tones, shortcut: nil),
            .action(.toggleSpeech, title: speechTitle, enabled: true, checked: i.settings.speech, shortcut: nil),
            .action(.toggleSilence, title: silenceTitle, enabled: i.started, checked: i.silenced, shortcut: nil),
        ]
        for kind in AnnounceKind.allCases {
            announce.append(.action(.announce(kind), title: kind.title, enabled: true, checked: kind.isOn(i.settings), shortcut: nil))
        }
        out.append(.submenu(announcementsTitle, announce))
        out.append(.action(.toggleReminder, title: reminderTitle(i.settings), enabled: true, checked: i.settings.reminderOn, shortcut: nil))

        var outputs: [MenuEntry] = [
            .action(.chooseOutput(nil), title: noOutputTitle, enabled: true, checked: i.chosenUID == nil, shortcut: nil)
        ]
        for d in i.outputs {
            outputs.append(.action(.chooseOutput(d.uid), title: StatusText.outputItemTitle(d), enabled: true,
                                   checked: i.chosenUID == d.uid, shortcut: nil))
        }
        out.append(.submenu(StatusText.outputMenuTitle, outputs))
        out.append(.action(.testAnnouncement, title: StatusText.testAnnouncementTitle, enabled: i.started && i.outputRunning,
                           checked: nil, shortcut: nil))
        out.append(.action(.rebuildPhrases, title: i.preparingVoices ? rebuildBusyTitle : rebuildTitle,
                           enabled: !i.preparingVoices, checked: nil, shortcut: nil))
        out.append(.separator)
        out.append(.action(.openSettings, title: settingsTitle, enabled: true, checked: nil, shortcut: nil))
        out.append(.action(.resetSettings, title: ResetSettings.menuTitle, enabled: i.started, checked: nil, shortcut: nil))
        out.append(.action(.openHelp, title: helpTitle, enabled: true, checked: nil, shortcut: nil))
        out.append(.action(.openWelcome, title: welcomeTitle, enabled: true, checked: nil, shortcut: nil))
        out.append(.action(.openAbout, title: aboutTitle, enabled: true, checked: nil, shortcut: nil))
        out.append(.action(.quit, title: StatusText.quitTitle, enabled: true, checked: nil, shortcut: nil))
        return out
    }
}

extension HotkeyText {
    static let unavailable = "Hotkey unavailable: used by another app"
}
