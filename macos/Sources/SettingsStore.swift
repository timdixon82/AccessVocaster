import Foundation

/// Stores the core's settings text as one file in the app's Application
/// Support folder. The core owns the schema; this only keeps the text. The
/// file is private to the user (mode 0600) and replaced atomically.
struct SettingsStore {
    static let maxBytes = 8192
    let directory: URL
    var file: URL { directory.appendingPathComponent("settings.json") }

    /// The default place: Application Support/AccessVocaster.
    static func standard() -> SettingsStore? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return SettingsStore(directory: base.appendingPathComponent("AccessVocaster", isDirectory: true))
    }

    /// True when a settings file is there, whether or not it can be read.
    var fileExists: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// The stored text, or nil when there is none or it is too large or not text.
    func load() -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attributes[.size] as? Int, size > 0, size <= SettingsStore.maxBytes,
              let data = try? Data(contentsOf: file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Write a temporary file in the same folder, then rename it over the
    /// real one, so a crash never leaves half a file.
    func save(_ text: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent("settings.json.\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temporary.path, file.path) != 0 {
            let code = errno
            try? FileManager.default.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}
