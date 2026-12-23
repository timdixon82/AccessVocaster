import Carbon.HIToolbox
import Foundation

/// The system's global hotkey service, behind a protocol so the rules can be
/// tested with a fake.
protocol HotkeyRegistrar: AnyObject {
    /// Registers one combination. False when the system refuses it, for
    /// example because another app already uses it.
    func register(id: Int, combo: HotkeyCombo, handler: @escaping () -> Void) -> Bool
    func unregisterAll()
}

/// Keeps the registered hotkeys equal to the settings. A hotkey only calls
/// `perform`; none of them can reach the device (R-0.1).
final class HotkeyCenter {
    private let registrar: HotkeyRegistrar
    private let perform: (HotkeyAction) -> Void
    private(set) var failed: Set<HotkeyAction> = []
    private var combos: [HotkeyCombo?] = [nil, nil, nil]
    private var suspended = false
    /// Called when the set of refused hotkeys changes.
    var onFailureChange: (() -> Void)?

    init(registrar: HotkeyRegistrar, perform: @escaping (HotkeyAction) -> Void) {
        self.registrar = registrar
        self.perform = perform
    }

    /// Make the registered keys equal to these.
    func apply(_ new: [HotkeyCombo?]) {
        combos = new
        refresh()
    }

    /// While the recorder listens, no hotkey is registered, so the key the
    /// user presses reaches the recorder and not the action.
    func setSuspended(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        refresh()
    }

    private func refresh() {
        registrar.unregisterAll()
        let before = failed
        failed = []
        guard !suspended else { return }
        for action in HotkeyAction.allCases {
            guard let combo = combos[action.rawValue], combo.problem == nil else { continue }
            let ok = registrar.register(id: action.rawValue, combo: combo) { [weak self] in self?.perform(action) }
            if !ok { failed.insert(action) }
        }
        if failed != before { onFailureChange?() }
    }
}

/// Carbon `RegisterEventHotKey`. It needs no Accessibility or Input
/// Monitoring permission, so the app never shows a permission prompt for it.
/// An event tap or a global NSEvent monitor would need one, and is not used.
final class CarbonHotkeys: HotkeyRegistrar {
    private var refs: [EventHotKeyRef] = []
    private var handlers: [UInt32: () -> Void] = [:]
    private var installed = false
    private static let signature: OSType = 0x4156_4B59  // "AVKY"
    private static weak var current: CarbonHotkeys?

    func register(id: Int, combo: HotkeyCombo, handler: @escaping () -> Void) -> Bool {
        install()
        var carbonMods: UInt32 = 0
        if combo.mods & HotkeyCombo.command != 0 { carbonMods |= UInt32(cmdKey) }
        if combo.mods & HotkeyCombo.shift != 0 { carbonMods |= UInt32(shiftKey) }
        if combo.mods & HotkeyCombo.option != 0 { carbonMods |= UInt32(optionKey) }
        if combo.mods & HotkeyCombo.control != 0 { carbonMods |= UInt32(controlKey) }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: CarbonHotkeys.signature, id: UInt32(id))
        let status = RegisterEventHotKey(UInt32(combo.code), carbonMods, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref)
        handlers[UInt32(id)] = handler
        return true
    }

    func unregisterAll() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs = []
        handlers = [:]
    }

    private func install() {
        guard !installed else { return }
        installed = true
        CarbonHotkeys.current = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if status == noErr, id.signature == CarbonHotkeys.signature {
                CarbonHotkeys.current?.handlers[id.id]?()
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
