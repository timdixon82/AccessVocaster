import Foundation

/// A diagnostic for the hardware latency check. Off unless the app is started
/// with the argument `--latency-probe`. It measures the software part only:
/// from the moment an announcement reaches the player to the moment the sound
/// is handed to the engine. It keeps numbers in memory and prints one summary
/// line of numbers to standard error when the app quits. It never records
/// text or device identifiers, and it has no network code. The device and
/// Bluetooth delay after the hand-off is not measured here; see
/// docs/evidence/audio-test-guide.md.
final class LatencyProbe {
    private let lock = NSLock()
    private var began: UInt64?
    private var millis: [Double] = []
    static let limit = 10_000

    /// An announcement reached the player.
    func begin() { lock.lock(); began = DispatchTime.now().uptimeNanoseconds; lock.unlock() }

    /// The sound was handed to the engine. Only the first hand-off after a begin counts.
    func scheduled() {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock(); defer { lock.unlock() }
        guard let start = began else { return }
        began = nil
        if millis.count < LatencyProbe.limit { millis.append(Double(now - start) / 1_000_000) }
    }

    /// One line of numbers, or nil when nothing was measured.
    func summary() -> String? {
        lock.lock(); let sorted = millis.sorted(); lock.unlock()
        guard !sorted.isEmpty else { return nil }
        let p99 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))]
        return String(format: "latency probe: n=%d median %.2f ms p99 %.2f ms max %.2f ms (software only)",
                      sorted.count, sorted[sorted.count / 2], p99, sorted[sorted.count - 1])
    }
}

/// Forwards everything to the real sink and tells the probe when sound is scheduled.
final class ProbingSink: AudioSink {
    private let inner: AudioSink
    private let probe: LatencyProbe
    init(_ inner: AudioSink, probe: LatencyProbe) { self.inner = inner; self.probe = probe }
    var isRunning: Bool { inner.isRunning }
    func start(deviceUID: String) throws { try inner.start(deviceUID: deviceUID) }
    func stop() { inner.stop() }
    func cancelPlayback() { inner.cancelPlayback() }
    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void) {
        probe.scheduled()
        inner.play(tone: tone, speech: speech, completion: completion)
    }
}
