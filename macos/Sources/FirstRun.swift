import Foundation

/// The first-run steps of design.md section 8: the welcome window once, then
/// after the first output is chosen the test announcement and "Ready.".
/// The app delegate acts on the answers; the steps live here so tests can run them.
struct FirstRun {
    private var awaitingOutput = false
    private(set) var readyAfterTest = false

    /// True when the welcome window should open. The seen flag is stored at once.
    mutating func launch(hub: SettingsHub) -> Bool {
        guard !hub.settings.welcomeSeen else { return false }
        awaitingOutput = true
        hub.set("welcome_seen", true)
        return true
    }

    /// True when the test announcement should play now.
    mutating func outputChosen(running: Bool) -> Bool {
        guard awaitingOutput, running else { return false }
        awaitingOutput = false
        readyAfterTest = true
        return true
    }

    /// True when "Ready." should play now.
    mutating func announcementFinished(_ id: UInt64, testID: UInt64?) -> Bool {
        guard readyAfterTest, id == testID else { return false }
        readyAfterTest = false
        return true
    }
}
