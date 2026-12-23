import AVFoundation
import CoreAudio
import Foundation

/// The real sink, on `AVAudioEngine`. This is the only file that uses
/// `AVAudioEngine`, and it always sets the output device to the chosen UID
/// before the engine starts. There is no code path that starts it on the
/// system default device.
final class EngineSink: AudioSink {
    enum StartError: Error { case unknownDevice, deviceRefused(OSStatus), engine(Error) }

    /// The tone sits a few dB below the speech (Q20).
    static let toneBelowSpeechDb: Float = -6

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var toneNode: AVAudioPlayerNode?
    private var speechNode: AVAudioPlayerNode?
    private var token = 0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(ToneBank.sampleRate), channels: 1, interleaved: false)!
    private var observer: NSObjectProtocol?
    /// Called on the main queue when the engine changed its configuration.
    var onConfigurationChange: (() -> Void)?

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return engine?.isRunning == true }

    func start(deviceUID: String) throws {
        stop()
        guard let device = CoreAudioDirectory.deviceID(forUID: deviceUID) else { throw StartError.unknownDevice }
        let engine = AVAudioEngine()
        // The output unit is pointed at the chosen device before anything runs.
        guard let unit = engine.outputNode.audioUnit else { throw StartError.deviceRefused(-1) }
        var id = device
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw StartError.deviceRefused(status) }
        let tone = AVAudioPlayerNode()
        let speech = AVAudioPlayerNode()
        for node in [tone, speech] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        tone.volume = pow(10, EngineSink.toneBelowSpeechDb / 20)
        engine.prepare()
        do { try engine.start() } catch { throw StartError.engine(error) }
        lock.lock()
        self.engine = engine
        toneNode = tone
        speechNode = speech
        lock.unlock()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.onConfigurationChange?()
        }
    }

    func stop() {
        cancelPlayback()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        lock.lock()
        let old = engine
        engine = nil
        toneNode = nil
        speechNode = nil
        lock.unlock()
        old?.stop()
    }

    func cancelPlayback() {
        lock.lock()
        token += 1
        let nodes = [toneNode, speechNode]
        lock.unlock()
        for node in nodes { node?.stop() }
    }

    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void) {
        lock.lock()
        guard let engine, engine.isRunning, let toneNode, let speechNode else { lock.unlock(); return }
        token += 1
        let mine = token
        lock.unlock()
        var parts: [(AVAudioPlayerNode, AVAudioPCMBuffer)] = []
        if let b = buffer(tone) { parts.append((toneNode, b)) }
        if let b = buffer(speech) { parts.append((speechNode, b)) }
        guard !parts.isEmpty else { completion(); return }
        let remaining = Counter(parts.count)
        for (node, b) in parts {
            node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                self.lock.lock(); let current = self.token == mine; self.lock.unlock()
                if current && remaining.decrementToZero() { completion() }
            }
        }
        // The same start time for both nodes, a few milliseconds ahead.
        let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.005))
        for (node, _) in parts { node.play(at: start) }
    }

    private func buffer(_ s: [Float]) -> AVAudioPCMBuffer? {
        guard !s.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(s.count)
        s.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
        return b
    }
}

private final class Counter {
    private var n: Int
    private let lock = NSLock()
    init(_ n: Int) { self.n = n }
    func decrementToZero() -> Bool { lock.lock(); defer { lock.unlock() }; n -= 1; return n == 0 }
}

/// Output devices as the Mac reports them, and a callback when they change.
final class CoreAudioDirectory: DeviceDirectory {
    /// Called on the main queue when a device is added, removed or dies.
    var onChange: (() -> Void)?
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var a = CoreAudioDirectory.address(selector)
        let handler: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async { self?.onChange?() }
        }
        AudioObjectAddPropertyListenerBlock(object, &a, DispatchQueue.main, handler)
    }

    /// Listen for devices coming and going.
    func startWatching() { listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) }

    /// Also listen for this device dying while it stays listed.
    /// shortcut: listeners are not removed when the choice changes; they are
    /// few and harmless, and a later step can tidy them.
    func watchAlive(uid: String) {
        if let device = CoreAudioDirectory.deviceID(forUID: uid) { listen(device, kAudioDevicePropertyDeviceIsAlive) }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var a = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    func isPresent(uid: String) -> Bool {
        guard let device = CoreAudioDirectory.deviceID(forUID: uid) else { return false }
        var a = CoreAudioDirectory.address(kAudioDevicePropertyDeviceIsAlive)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &alive) == noErr && alive == 1 && CoreAudioDirectory.hasOutput(device)
    }

    private static func hasOutput(_ device: AudioDeviceID) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &cf) == noErr else { return nil }
        return cf?.takeRetainedValue() as String?
    }

    /// Every device that has an output.
    static func outputDevices() -> [OutputDevice] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutput(id), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let name = string(id, kAudioObjectPropertyName) ?? "Unnamed output"
            let maker = string(id, kAudioObjectPropertyManufacturer) ?? ""
            var t = address(kAudioDevicePropertyTransportType)
            var transport: UInt32 = 0
            var tsize = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(id, &t, 0, nil, &tsize, &transport)
            let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            let vocaster = (name + " " + maker).localizedCaseInsensitiveContains("vocaster")
                || maker.localizedCaseInsensitiveContains("focusrite")
            return OutputDevice(uid: uid, name: name, isBluetooth: bluetooth, isVocaster: vocaster)
        }
    }
}
