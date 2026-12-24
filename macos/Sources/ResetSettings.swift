import Foundation

/// "Reset all settings to defaults": the words, the defaults patch and the
/// steps that touch the settings and the login item. The window and the audio
/// are the app delegate's. Nothing here writes to the device, and the speech
/// cache is left alone (it has its own item).
enum ResetSettings {
    static let menuTitle = "Reset all settings to defaults"
    static let alertTitle = "Reset all settings to defaults?"
    static let alertText = "This turns every setting back to its default, turns off Launch at login, removes your shortcuts and the chosen output, and then starts the welcome steps again. Saved speech is kept. Nothing on the device changes."
    static let confirmTitle = "Reset all settings"
    static let failedTitle = "Settings could not be reset"
    static let failedText = "Your settings were not changed. Try again, or quit the app and remove the AccessVocaster folder in Application Support."

    /// Every key the core stores, at its default. The core merges missing
    /// keys, so this one text puts the whole file back to defaults. A hotkey
    /// of 0 is unset. The seen flag goes back to false so the welcome shows.
    static var defaultsPatch: [String: Any] {
        var patch: [String: Any] = [
            "speech": true, "tones": true, "reminder_host": false, "reminder_guest": false, "reminder_seconds": 30,
            "announce_gain": true, "announce_gain_host": true, "announce_gain_guest": true, "announce_mute": true,
            "announce_selection": true, "announce_connection": true, "announce_reminder": true, "announce_enhance": true,
            "announce_phantom": true, "announce_autogain": true, "announce_bluetooth": true,
            "voice": "", "rate_percent": 100, "speech_volume": 100, "tone_volume": 100,
            "welcome_seen": false, "output_uid": "", "notified_firmware": "",
        ]
        for action in HotkeyAction.allCases { patch[action.key] = 0 }
        return patch
    }

    struct Outcome: Equatable {
        /// The core accepted the defaults. When false nothing else was changed.
        var settingsReset: Bool
        /// Launch at login could not be turned off, with the system's reason.
        var loginItemError: String?
    }

    /// Settings first; the login item only after they were written.
    static func perform(hub: SettingsHub, loginItem: LoginItem) -> Outcome {
        guard hub.set(defaultsPatch) == 0 else { return Outcome(settingsReset: false, loginItemError: nil) }
        var error: String?
        if loginItem.status == .on || loginItem.status == .requiresApproval {
            do { try loginItem.setEnabled(false) } catch let e { error = reason(e) }
        }
        return Outcome(settingsReset: true, loginItemError: error)
    }

    private static func reason(_ e: Error) -> String { (e as? LocalizedError)?.errorDescription ?? e.localizedDescription }
}
