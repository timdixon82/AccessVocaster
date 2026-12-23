import Foundation

/// A global hotkey as the core stores it: a key code and modifier bits.
/// The core is the authority on the rules (settings.rs); `allowed` repeats
/// them so the recorder can say why a combination was refused.
struct HotkeyCombo: Equatable {
    static let command: UInt8 = 1
    static let shift: UInt8 = 2
    static let control: UInt8 = 4
    static let option: UInt8 = 8

    var code: UInt16
    var mods: UInt8

    /// The one whole number the core stores. Never zero for a real combination.
    var encoded: UInt32 { (UInt32(mods) << 16) | UInt32(code) }

    static func decode(_ n: UInt32) -> HotkeyCombo? {
        guard n != 0, n >> 16 <= 15 else { return nil }
        let combo = HotkeyCombo(code: UInt16(n & 0xFFFF), mods: UInt8(n >> 16))
        return combo.problem == nil ? combo : nil
    }

    enum Problem: Equatable {
        /// No Command, Control or Option: a single character (WCAG 2.1.4).
        case needsModifier
        /// Control and Option together are the VoiceOver keys.
        case screenReaderKeys
    }

    var problem: Problem? {
        if mods & (HotkeyCombo.command | HotkeyCombo.control | HotkeyCombo.option) == 0 { return .needsModifier }
        if mods & (HotkeyCombo.control | HotkeyCombo.option) == (HotkeyCombo.control | HotkeyCombo.option) { return .screenReaderKeys }
        return nil
    }
}

/// The three actions that can have a global hotkey, in settings order.
enum HotkeyAction: Int, CaseIterable {
    case speakStatus = 0, reminder, silence

    /// The settings key (HOTKEY_KEYS in the core).
    var key: String { ["hotkey_speak_status", "hotkey_reminder", "hotkey_silence"][rawValue] }
    var label: String { ["Speak status", "Reminder while muted, on or off", "Silence announcements for now"][rawValue] }
}

/// The settings the app reads, parsed from the core's JSON text. The core
/// validates; this only reads. A missing or wrong value falls back to the default.
struct AppSettings: Equatable {
    var speech = true
    var tones = true
    var reminderHost = false
    var reminderGuest = false
    var reminderSeconds = 30
    var announceMute = true
    var announceGain = true
    var announceGainHost = true
    var announceGainGuest = true
    var announceSelection = true
    var announceEnhance = true
    var announcePhantom = true
    var announceAutoGain = true
    var announceConnection = true
    var announceBluetooth = true
    var announceReminder = true
    var voice = ""
    var ratePercent = 100
    var speechVolume = 100
    var toneVolume = 100
    var welcomeSeen = false
    var outputUID = ""
    var hotkeys: [HotkeyCombo?] = [nil, nil, nil]

    /// The reminder is on when either microphone has it on.
    var reminderOn: Bool { reminderHost || reminderGuest }

    /// Nil when the text is not a JSON object.
    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func flag(_ key: String, _ fallback: Bool) -> Bool { object[key] as? Bool ?? fallback }
        func number(_ key: String, _ fallback: Int) -> Int { (object[key] as? NSNumber).map { $0.intValue } ?? fallback }
        speech = flag("speech", speech)
        tones = flag("tones", tones)
        reminderHost = flag("reminder_host", reminderHost)
        reminderGuest = flag("reminder_guest", reminderGuest)
        reminderSeconds = number("reminder_seconds", reminderSeconds)
        announceMute = flag("announce_mute", announceMute)
        announceGain = flag("announce_gain", announceGain)
        announceGainHost = flag("announce_gain_host", announceGainHost)
        announceGainGuest = flag("announce_gain_guest", announceGainGuest)
        announceSelection = flag("announce_selection", announceSelection)
        announceEnhance = flag("announce_enhance", announceEnhance)
        announcePhantom = flag("announce_phantom", announcePhantom)
        announceAutoGain = flag("announce_autogain", announceAutoGain)
        announceConnection = flag("announce_connection", announceConnection)
        announceBluetooth = flag("announce_bluetooth", announceBluetooth)
        announceReminder = flag("announce_reminder", announceReminder)
        voice = object["voice"] as? String ?? ""
        ratePercent = number("rate_percent", ratePercent)
        speechVolume = number("speech_volume", speechVolume)
        toneVolume = number("tone_volume", toneVolume)
        welcomeSeen = flag("welcome_seen", welcomeSeen)
        outputUID = object["output_uid"] as? String ?? ""
        for action in HotkeyAction.allCases {
            hotkeys[action.rawValue] = UInt32(exactly: number(action.key, 0)).flatMap(HotkeyCombo.decode)
        }
    }

    init() {}

    // MARK: how settings drive speech and sound

    /// 100 percent is the system's normal rate. The system range is 0 to 1.
    static func speechRate(percent: Int) -> Float {
        min(max(AppSettings.normalRate * Float(percent) / 100, 0.05), 1)
    }
    /// What AVSpeechUtteranceDefaultSpeechRate holds (0.5), kept here so the
    /// maths is testable without AVFoundation.
    static let normalRate: Float = 0.5

    /// 0 to 1. The top of the slider is the tone bank's cap, never above it.
    static func level(percent: Int) -> Float { Float(min(max(percent, 0), 100)) / 100 }

    var speechRate: Float { AppSettings.speechRate(percent: ratePercent) }
    var speechLevel: Float { AppSettings.level(percent: speechVolume) }
    var toneLevel: Float { AppSettings.level(percent: toneVolume) }
}

/// Builds the small JSON text that changes one setting. The core merges
/// missing keys, so one key at a time is enough.
enum SettingsPatch {
    static func make(_ key: String, _ value: Any) -> String {
        let object: [String: Any] = [key: value]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}

/// Words for a hotkey, for the recorder's value and the menu.
enum HotkeyText {
    /// "none" when unset (design.md section 5).
    static func words(_ combo: HotkeyCombo?) -> String {
        guard let combo else { return "none" }
        var parts: [String] = []
        if combo.mods & HotkeyCombo.control != 0 { parts.append("Control") }
        if combo.mods & HotkeyCombo.option != 0 { parts.append("Option") }
        if combo.mods & HotkeyCombo.shift != 0 { parts.append("Shift") }
        if combo.mods & HotkeyCombo.command != 0 { parts.append("Command") }
        parts.append(keyName(combo.code))
        return parts.joined(separator: " ")
    }

    /// ANSI key codes for letters and digits, and the common named keys.
    static let names: [UInt16: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L",
        46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W",
        7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Escape",
        123: "Left Arrow", 124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
        27: "Minus", 24: "Equals", 33: "Left Bracket", 30: "Right Bracket", 41: "Semicolon",
        39: "Quote", 43: "Comma", 47: "Period", 44: "Slash", 42: "Backslash", 50: "Grave Accent",
    ]

    static func keyName(_ code: UInt16) -> String { names[code] ?? "key \(code)" }

    /// The menu key equivalent for a letter or digit, lower case. Other keys
    /// have none, and the menu does not show them.
    static func menuCharacter(_ code: UInt16) -> String? {
        guard let name = names[code], name.count == 1 else { return nil }
        return name.lowercased()
    }
}
