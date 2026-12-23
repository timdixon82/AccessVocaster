import Foundation

/// The settings the user sees. Every change goes to the core, which checks
/// the range and hands back the text to store; this keeps a parsed copy and
/// tells the observers. No Save button: a change applies and persists at once.
final class SettingsHub {
    private(set) var settings = AppSettings()
    private let read: () -> String?
    private let write: (String) -> Int32
    private var observers: [(AppSettings) -> Void] = []

    /// `read` gives the core's settings text, `write` applies a text and
    /// returns the core's code (0 is fine).
    init(read: @escaping () -> String?, write: @escaping (String) -> Int32) {
        self.read = read
        self.write = write
    }

    convenience init(bridge: CoreBridge) {
        self.init(read: { bridge.currentSettings() }, write: { bridge.applySettings($0) })
    }

    func observe(_ body: @escaping (AppSettings) -> Void) { observers.append(body) }

    /// Read the core's text again and tell the observers.
    func reload() {
        if let text = read(), let parsed = AppSettings(json: text) { settings = parsed }
        for body in observers { body(settings) }
    }

    /// Change one setting. Returns the core's code; on a refusal nothing changed.
    @discardableResult
    func set(_ key: String, _ value: Any) -> Int32 {
        let code = write(SettingsPatch.make(key, value))
        if code == 0 { reload() }
        return code
    }

    /// Several keys at once, applied together or not at all.
    @discardableResult
    func set(_ pairs: [String: Any]) -> Int32 {
        guard let data = try? JSONSerialization.data(withJSONObject: pairs),
              let text = String(data: data, encoding: .utf8) else { return 1 }
        let code = write(text)
        if code == 0 { reload() }
        return code
    }
}

/// 4b kept the chosen output in the app's preferences. It now lives in the
/// core settings. Read once, copied, then the old key is deleted.
enum LegacyOutputKey {
    static let key = "outputUID"

    /// The UID to start with: the core settings first, then the old key.
    static func launchUID(storedSettings: String?, defaults: UserDefaults) -> String? {
        if let storedSettings, let parsed = AppSettings(json: storedSettings), !parsed.outputUID.isEmpty { return parsed.outputUID }
        let old = defaults.string(forKey: key)
        return old?.isEmpty == false ? old : nil
    }

    /// After the core started: move the old value in if the core has none.
    /// The old key goes only when it is empty, the core already has a choice,
    /// or the core accepted the copy. A refusal keeps it for the next launch.
    static func migrate(defaults: UserDefaults, hub: SettingsHub) {
        guard let old = defaults.string(forKey: key) else { return }
        if old.isEmpty || !hub.settings.outputUID.isEmpty || hub.set("output_uid", old) == 0 {
            defaults.removeObject(forKey: key)
        }
    }
}
