import Foundation

/// What the core reports, as plain Swift values. No text.
enum StatusKind: Int32 {
    case noOutput = 0
    case outputLost = 1
    case notConnected = 2
    case running = 3
    case paused = 4
    case busy = 5
    case failed = 6
}

enum MuteState: Int32 {
    case live = 0
    case muted = 1
    case unknown = 2
}

struct CoreStatus: Equatable {
    var kind: StatusKind
    var mute: [MuteState]
    var gain: [Int?]
    /// 0 Host, 1 Guest, nil unknown.
    var selection: Int?
    var untestedFirmware: String?

    static let startup = CoreStatus(kind: .notConnected, mute: [.unknown, .unknown], gain: [nil, nil], selection: nil, untestedFirmware: nil)
    static let failed = CoreStatus(kind: .failed, mute: [.unknown, .unknown], gain: [nil, nil], selection: nil, untestedFirmware: nil)
}

/// The one table of words the menu bar item and the menu show. The wording
/// is design.md sections 2 and 9. Tested as text in Tests/main.swift.
enum StatusText {
    static let appName = "AccessVocaster"
    static let internalError = "AccessVocaster, internal error. Microphone state unknown."

    private static let names = ["Host", "Guest"]

    private static func word(_ m: MuteState) -> String {
        switch m {
        case .live: return "live"
        case .muted: return "muted"
        case .unknown: return "state unknown"
        }
    }

    /// The accessible label of the menu bar item: app name, then the state.
    static func label(_ s: CoreStatus) -> String {
        switch s.kind {
        case .failed: return internalError
        case .paused: return "\(appName), paused."
        case .noOutput: return "\(appName), no output."
        case .outputLost: return "\(appName), output lost."
        case .busy: return "\(appName), Vocaster Hub is using the device."
        case .notConnected: return "\(appName), not connected."
        case .running:
            let mics = zip(names, s.mute).map { "\($0) \(word($1))" }.joined(separator: ", ")
            var text = "\(appName), \(mics)."
            if let firmware = s.untestedFirmware { text += " Firmware \(firmware) untested." }
            return text
        }
    }

    /// The first line of the menu: the state in a sentence or two.
    static func statusLine(_ s: CoreStatus) -> String {
        switch s.kind {
        case .failed: return internalError
        case .paused: return "Paused."
        case .noOutput: return "No output chosen. Announcements are silent."
        case .outputLost: return "Output lost. Announcements stopped."
        case .busy: return "Vocaster Hub is using the device. Close Hub to let AccessVocaster read."
        case .notConnected: return "Vocaster not connected. Microphone state unknown."
        case .running:
            var parts = zip(names, s.mute).map { "\($0) \(word($1))." }
            if let mic = s.selection, mic >= 0, mic < names.count { parts.append("Selected: \(names[mic]).") }
            return parts.joined(separator: " ")
        }
    }

    /// An extra menu line, only for untested firmware (design.md section 9).
    static func firmwareLine(_ s: CoreStatus) -> String? {
        guard s.kind == .running, let firmware = s.untestedFirmware else { return nil }
        return "Firmware \(firmware) has not been tested. Only checked controls are announced."
    }

    /// The word for the icon shape (also shown as a tooltip).
    static let speakStatusTitle = "Speak status"
    static let quitTitle = "Quit AccessVocaster"
}
