import Foundation

/// The only door to sound. The real one is `EngineSink`; tests use a null or
/// simulated sink. No other code path plays sound (step 4 brief 4.1 item 1).
///
/// There is deliberately no way to start without a device UID: nothing in
/// this protocol can reach the default output.
protocol AudioSink: AnyObject {
    /// True while the engine runs on the chosen device.
    var isRunning: Bool { get }
    /// Start the engine on this device only. Throws when it cannot.
    func start(deviceUID: String) throws
    /// Stop the engine and cut any sound.
    func stop()
    /// Schedule the tone and the speech to begin at the same instant (Q20).
    /// Either may be empty. `completion` runs when everything was heard to
    /// the end. A cut announcement never completes, so it is never reported
    /// done.
    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void)
    /// Cut the sound that is playing now, without stopping the engine.
    func cancelPlayback()
}

/// What the Mac knows about output devices.
protocol DeviceDirectory: AnyObject {
    func isPresent(uid: String) -> Bool
}

struct OutputDevice: Equatable {
    var uid: String
    var name: String
    var isBluetooth: Bool
    /// The Vocaster's own output, which callers and recordings can hear.
    var isVocaster: Bool
}

/// Owns the choice of output and what happens when it goes and returns.
/// Reports to the core with the `AV_OUTPUT_*` values. All calls on one queue
/// (the main queue in the app).
final class OutputManager {
    enum Phase: Equatable { case none, running, lost }

    private let sink: AudioSink
    private let directory: DeviceDirectory
    private let report: (Int32) -> Void
    private let flush: () -> Void
    private let failed: (String) -> Void
    private let restarted: () -> Void
    private(set) var phase: Phase = .none
    private(set) var chosenUID: String?

    /// `report` gets `AV_OUTPUT_*`. `flush` drops everything queued for the
    /// old output. `restarted` runs after a configuration change restarted the
    /// engine on the same output. `failed` gets a reason in words when the engine will not start.
    init(sink: AudioSink, directory: DeviceDirectory, report: @escaping (Int32) -> Void,
         flush: @escaping () -> Void, failed: @escaping (String) -> Void = { _ in },
         restarted: @escaping () -> Void = {}) {
        self.sink = sink
        self.directory = directory
        self.report = report
        self.flush = flush
        self.failed = failed
        self.restarted = restarted
    }

    /// At launch: start on the saved device if it is there. Returns the state
    /// to hand to the core. Nothing is reported from here.
    func restore(uid: String?) -> Int32 {
        guard let uid else { phase = .none; chosenUID = nil; return Int32(AV_OUTPUT_NONE_CHOSEN) }
        chosenUID = uid
        if tryStart() { return Int32(AV_OUTPUT_AVAILABLE) }
        return Int32(AV_OUTPUT_LOST)
    }

    /// The user picked an output, or none (nil). Choosing is never announced
    /// as "resumed".
    func choose(_ uid: String?) {
        flush()
        sink.stop()
        guard let uid else {
            chosenUID = nil
            phase = .none
            report(Int32(AV_OUTPUT_NONE_CHOSEN))
            return
        }
        chosenUID = uid
        if tryStart() { report(Int32(AV_OUTPUT_CHOSEN)) } else { report(Int32(AV_OUTPUT_LOST)) }
    }

    /// A device appeared, went, or its alive state changed.
    func devicesChanged() {
        guard let uid = chosenUID, phase != .none else { return }
        let present = directory.isPresent(uid: uid)
        if phase == .running && !present {
            flush()
            sink.stop()
            phase = .lost
            report(Int32(AV_OUTPUT_LOST))
        } else if phase == .lost && present {
            if tryStart() { report(Int32(AV_OUTPUT_AVAILABLE)) }
        }
    }

    /// The engine changed its configuration (for example a sample rate
    /// change). Rebuild on the same device only.
    func configurationChanged() {
        guard phase == .running, let uid = chosenUID else { return }
        flush()
        sink.stop()
        if directory.isPresent(uid: uid), tryStart() { restarted(); return }
        phase = .lost
        report(Int32(AV_OUTPUT_LOST))
    }

    /// Only ever starts on the chosen UID.
    private func tryStart() -> Bool {
        guard let uid = chosenUID, directory.isPresent(uid: uid) else { phase = .lost; return false }
        do {
            try sink.start(deviceUID: uid)
            phase = .running
            return true
        } catch {
            phase = .lost
            failed("\(error)")
            return false
        }
    }
}
