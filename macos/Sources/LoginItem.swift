import Foundation
import ServiceManagement

/// The login item, as the Settings window needs it.
enum LoginItemStatus: Equatable {
    case off
    case on
    /// Registered, but the user must allow it in System Settings.
    case requiresApproval
    /// The system cannot register this build (for example it runs outside /Applications).
    case unavailable
}

protocol LoginItem: AnyObject {
    var status: LoginItemStatus { get }
    /// Throws with the system's reason when it cannot change.
    func setEnabled(_ enabled: Bool) throws
}

/// `SMAppService.mainApp`, macOS 13 and later. The only way a login item is
/// ever written. Off by default: nothing registers unless the user ticks the box.
final class SystemLoginItem: LoginItem {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .notRegistered: return .off
        case .requiresApproval: return .requiresApproval
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// Words for the check box. Its value is the one statement of the state.
enum LoginItemText {
    static let label = "Launch at login"

    /// The value read by a screen reader, in words.
    static func value(_ s: LoginItemStatus) -> String {
        switch s {
        case .off: return "off"
        case .on: return "on"
        case .requiresApproval: return "requires approval"
        case .unavailable: return "unavailable"
        }
    }

    /// The route in text, shown only when something is needed. Never shown when the state is plain on or off.
    static func help(_ s: LoginItemStatus) -> String? {
        switch s {
        case .requiresApproval:
            return "To finish, open System Settings, choose General, then Login Items, and allow AccessVocaster."
        case .unavailable:
            return "Launch at login is not available for this copy. Move AccessVocaster to the Applications folder and open it again."
        case .off, .on: return nil
        }
    }

    static func failure(_ reason: String) -> String {
        "Launch at login could not be changed. \(reason)"
    }
}
