import AVFoundation
import Foundation

/// Speech is made on the user's own Mac, into memory or a file. Nothing here
/// plays. The synthesiser's `write` call hands back buffers instead of
/// speaking, and `say` is only ever run with `-o`, to a file, at cache build
/// time. scripts/check-swift-audio-rules.sh keeps it that way.

enum SpeechError: Error { case noBuffers, timedOut, badFormat, say(Int32) }

/// Converts any PCM buffers to 48 kHz mono Float.
final class MonoConverter {
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(ToneBank.sampleRate), channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private(set) var samples: [Float] = []

    func add(_ buffer: AVAudioPCMBuffer) throws {
        guard buffer.frameLength > 0 else { return }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { throw SpeechError.badFormat }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { throw SpeechError.badFormat }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied { inputStatus.pointee = .noDataNow; return nil }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || error != nil { throw SpeechError.badFormat }
        if let data = out.floatChannelData?[0] {
            samples += UnsafeBufferPointer(start: data, count: Int(out.frameLength))
        }
    }
}

/// `AVSpeechSynthesizer.write`: buffers come back instead of sound. The
/// synthesiser is made and used on the main queue, and nothing blocks, so a
/// voice that never answers only costs the timeout.
final class WriteSynthesiser: Synthesiser {
    private let timeout: TimeInterval
    init(timeout: TimeInterval = 10) { self.timeout = timeout }

    /// One render: collects buffers, finishes once.
    private final class Job {
        let synth = AVSpeechSynthesizer()
        let converter = MonoConverter()
        let lock = NSLock()
        var finished = false
        var failure: Error?
        let completion: (Result<[Float], Error>) -> Void
        init(_ completion: @escaping (Result<[Float], Error>) -> Void) { self.completion = completion }

        func finish(_ error: Error?) {
            lock.lock()
            if finished { lock.unlock(); return }
            finished = true
            let problem = error ?? failure
            lock.unlock()
            if let problem { completion(.failure(problem)); return }
            completion(converter.samples.isEmpty ? .failure(SpeechError.noBuffers) : .success(converter.samples))
        }

        func add(_ pcm: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            if finished { return }
            do { try converter.add(pcm) } catch { failure = error }
        }
    }

    func render(_ text: String, key: CacheKey, completion: @escaping (Result<[Float], Error>) -> Void) {
        DispatchQueue.main.async {
            let job = Job(completion)
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(identifier: key.voice) ?? AVSpeechSynthesisVoice(language: key.language)
            utterance.rate = key.rate
            job.synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 { job.finish(nil) } else { job.add(pcm) }
            }
            // The job is kept alive by this closure until it finishes or times out.
            DispatchQueue.main.asyncAfter(deadline: .now() + self.timeout) { job.finish(SpeechError.timedOut) }
        }
    }
}

/// `/usr/bin/say -o <file>`: the fallback for a voice that cannot write
/// buffers. Absolute path, empty environment, text through standard input so
/// no text is ever read as an option. The file lives in `scratch` only for
/// the length of the call.
final class SayFileSynthesiser: Synthesiser {
    private let scratch: URL
    private let executable: String
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "org.accessvocaster.speech.say")
    /// `executable` and `timeout` are only changed by tests. A say that has
    /// not finished after `timeout` seconds is stopped, so a hung process can
    /// never hold the speech queue.
    init(scratch: URL, executable: String = "/usr/bin/say", timeout: TimeInterval = 15) {
        self.scratch = scratch
        self.executable = executable
        self.timeout = timeout
    }

    func render(_ text: String, key: CacheKey, completion: @escaping (Result<[Float], Error>) -> Void) {
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let out = self.scratch.appendingPathComponent(UUID().uuidString + ".caf")
                defer { try? FileManager.default.removeItem(at: out) }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: self.executable)
                process.environment = [:]
                // Words per minute from the 0 to 1 rate: 0.5 is about 180.
                let wpm = max(80, min(400, Int(key.rate * 360)))
                process.arguments = ["-o", out.path, "--data-format=LEF32@48000", "-r", String(wpm), "-f", "-"]
                let input = Pipe()
                process.standardInput = input
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                try process.run()
                // A write to a pipe that say already closed must not raise a
                // signal or an exception: it only means say is finished.
                let writer = input.fileHandleForWriting
                _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? writer.write(contentsOf: Data(text.utf8))
                try? writer.close()
                if exited.wait(timeout: .now() + self.timeout) == .timedOut {
                    process.terminate()
                    _ = exited.wait(timeout: .now() + 2)
                    throw SpeechError.timedOut
                }
                guard process.terminationStatus == 0 else { throw SpeechError.say(process.terminationStatus) }
                let file = try AVAudioFile(forReading: out)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw SpeechError.badFormat }
                try file.read(into: buffer)
                let converter = MonoConverter()
                try converter.add(buffer)
                completion(converter.samples.isEmpty ? .failure(SpeechError.noBuffers) : .success(converter.samples))
            } catch {
                completion(.failure(error))
            }
        }
    }
}
