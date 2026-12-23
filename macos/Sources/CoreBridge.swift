import Foundation

/// One announcement from the core, copied out of the callback.
struct AnnouncementInfo: Equatable {
    var id: UInt64
    var text: String
    var phraseKey: String
    var untestedNotice: Bool
    /// `AV_TONE_*`.
    var tone: Int32 = 0
}

/// Where announcements go. In this step the only sink writes text to the
/// status line and plays nothing: audio comes with the audio step, and
/// nothing plays until an output is chosen.
protocol AnnouncementSink: AnyObject {
    func show(_ announcement: AnnouncementInfo)
}

/// Owns the Rust core through the C interface. Every call into the core runs
/// on one serial queue. Callbacks arrive on that queue and are passed on to
/// `callbackQueue` (the main queue in the app).
final class CoreBridge {
    enum StartError: Error { case versionMismatch, noCore }

    /// Whether to tell the core an announcement is done. The untested
    /// firmware notice is never done here: marking it done records it as
    /// spoken and saves that, and nothing is spoken until the audio step.
    static func completesAtOnce(_ a: AnnouncementInfo) -> Bool { !a.untestedNotice }

    private let queue = DispatchQueue(label: "org.accessvocaster.core")
    private let callbackQueue: DispatchQueue
    private let store: SettingsStore?
    private var core: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private weak var sink: AnnouncementSink?
    private let abiVersion: () -> UInt32
    private let makeCore: () -> OpaquePointer?
    private let pollCore: (OpaquePointer, UInt64) -> Int32
    private var problems: [Problem] = []
    private var pollFailed = false
    var onStatus: ((CoreStatus) -> Void)?
    /// Called on the core queue for each announcement, before the main queue
    /// sees it. When set, the handler plays the announcement and must call
    /// `announcementDone` once it was heard; nothing is marked done here.
    var onAnnouncementOnCoreQueue: ((AnnouncementInfo) -> Void)?
    /// The full list of current problems, each time it changes.
    var onProblems: (([Problem]) -> Void)?

    /// `abiVersion` and `makeCore` default to the real library; tests replace them.
    init(store: SettingsStore?, sink: AnnouncementSink?, callbackQueue: DispatchQueue = .main,
         abiVersion: @escaping () -> UInt32 = { av_abi_version() },
         makeCore: @escaping () -> OpaquePointer? = { av_new() },
         pollCore: @escaping (OpaquePointer, UInt64) -> Int32 = { av_poll($0, $1) }) {
        self.pollCore = pollCore
        self.store = store
        self.sink = sink
        self.callbackQueue = callbackQueue
        self.abiVersion = abiVersion
        self.makeCore = makeCore
    }

    deinit { shutdown() }

    /// Refuses to start when the library and the header disagree. A failed
    /// start is also reported through `onProblems`.
    /// `initialOutput` is an `AV_OUTPUT_*` value, given to the core before the
    /// first poll, so nothing is announced to an output that is not there.
    func start(initialOutput: Int32 = Int32(AV_OUTPUT_NONE_CHOSEN)) throws {
        guard abiVersion() == AV_ABI_VERSION else {
            queue.sync { add(.versionMismatch) }
            throw StartError.versionMismatch
        }
        try queue.sync {
            guard let handle = makeCore() else { add(.noCore); throw StartError.noCore }
            core = handle
            var table = av_callbacks(
                announcement: { user, a in CoreBridge.from(user)?.receive(announcement: a) },
                status_changed: { user, s in CoreBridge.from(user)?.receive(status: s) },
                settings_changed: { user, json in CoreBridge.from(user)?.persist(json) },
                notice_seen_persist: { user, json in CoreBridge.from(user)?.persist(json) })
            _ = av_set_callbacks(handle, &table, Unmanaged.passUnretained(self).toOpaque())
            _ = av_on_output_state_changed(handle, initialOutput)
            if let stored = store?.load() {
                // A stored text the core refuses is ignored: defaults apply, and the menu says so.
                if stored.withCString({ av_settings_set(handle, $0) }) != AV_OK { add(.settingsRefused) }
            } else if store?.fileExists == true {
                add(.settingsRefused)
            }
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(50))
        t.setEventHandler { [weak self] in
            guard let self, let core = self.core else { return }
            if self.pollCore(core, CoreBridge.nowMs()) != AV_OK, !self.pollFailed {
                self.pollFailed = true
                self.add(.pollFailed)
            }
        }
        timer = t
        t.resume()
    }

    /// Stops the timer, the reader and the core. Safe to call twice.
    func shutdown() {
        timer?.cancel()
        timer = nil
        queue.sync {
            if let core { _ = av_free(core) }
            core = nil
        }
    }

    func sleep() { call { av_on_sleep($0) } }
    func wake() { call { av_on_wake($0) } }
    func requestStatusSpeech() { call { av_request_status_speech($0) } }
    func requestTestAnnouncement() { call { av_request_test_announcement($0) } }

    /// The chosen output changed (`AV_OUTPUT_*`). Calls stay in order on the core queue.
    func outputChanged(_ state: Int32) { call { av_on_output_state_changed($0, state) } }

    /// The sound of this announcement was heard to the end.
    func announcementDone(_ id: UInt64) { call { av_on_announcement_done($0, id) } }

    /// Apply settings text. Returns the core's validation code (0 is fine).
    func applySettings(_ json: String) -> Int32 {
        queue.sync {
            guard let core else { return AV_ERR_NULL }
            return json.withCString { av_settings_set(core, $0) }
        }
    }

    /// The core's settings text, or nil when there is no core.
    func currentSettings() -> String? {
        queue.sync {
            guard let core else { return nil }
            let length = av_settings_get(core, nil, 0)
            guard length > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(length) + 1)
            guard av_settings_get(core, &buffer, buffer.count) > 0 else { return nil }
            return String(cString: buffer)
        }
    }

    /// "Silence for now": stops announcements until turned off again.
    func setSilenced(_ silenced: Bool) { call { av_set_silenced($0, silenced ? 1 : 0) } }

    /// Only on the core queue.
    private func add(_ problem: Problem) {
        guard !problems.contains(problem) else { return }
        problems.append(problem)
        publishProblems()
    }

    private func remove(_ problem: Problem) {
        guard problems.contains(problem) else { return }
        problems.removeAll { $0 == problem }
        publishProblems()
    }

    private func publishProblems() {
        let list = problems
        callbackQueue.async { [weak self] in self?.onProblems?(list) }
    }

    private func call(_ body: @escaping (OpaquePointer) -> Int32) {
        queue.async { [weak self] in
            guard let core = self?.core else { return }
            _ = body(core)
        }
    }

    private static func nowMs() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    private static func from(_ user: UnsafeMutableRawPointer?) -> CoreBridge? {
        guard let user else { return nil }
        return Unmanaged<CoreBridge>.fromOpaque(user).takeUnretainedValue()
    }

    // The strings are valid only inside the callback: copy now.
    private func receive(announcement a: UnsafePointer<av_announcement>?) {
        guard let a = a?.pointee else { return }
        let info = AnnouncementInfo(
            id: a.id,
            text: a.text.map { String(cString: $0) } ?? "",
            phraseKey: a.phrase_key.map { String(cString: $0) } ?? "",
            untestedNotice: a.untested_notice == 1,
            tone: a.tone)
        callbackQueue.async { [weak self] in self?.sink?.show(info) }
        // With audio attached, the player reports done after the sound. Without
        // it (tests), a plain announcement is done at once and the untested
        // firmware notice stays open: it was not spoken.
        if let handler = onAnnouncementOnCoreQueue { handler(info); return }
        guard CoreBridge.completesAtOnce(info) else { return }
        queue.async { [weak self] in
            guard let core = self?.core else { return }
            _ = av_on_announcement_done(core, info.id)
        }
    }

    private func receive(status s: UnsafePointer<av_status>?) {
        guard var raw = s?.pointee else { return }
        let firmware = withUnsafeBytes(of: &raw.untested_firmware) { buffer -> String? in
            let text = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            return text.isEmpty ? nil : text
        }
        let status = CoreStatus(
            kind: StatusKind(rawValue: raw.kind) ?? .failed,
            mute: [MuteState(rawValue: raw.mute.0) ?? .unknown, MuteState(rawValue: raw.mute.1) ?? .unknown],
            gain: [raw.gain_db.0 >= 0 ? Int(raw.gain_db.0) : nil, raw.gain_db.1 >= 0 ? Int(raw.gain_db.1) : nil],
            selection: raw.selection >= 0 ? Int(raw.selection) : nil,
            untestedFirmware: firmware)
        callbackQueue.async { [weak self] in self?.onStatus?(status) }
    }

    private func persist(_ json: UnsafePointer<CChar>?) {
        guard let json else { return }
        // A failed write leaves the old file; say so in the menu.
        guard let store else { return }
        do {
            try store.save(String(cString: json))
            remove(.saveFailed)
        } catch {
            add(.saveFailed)
        }
    }
}
