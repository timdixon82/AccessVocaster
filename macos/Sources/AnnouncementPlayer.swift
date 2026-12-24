import Foundation

/// Where a phrase comes from when it is cached, and how it is made when it is not.
protocol PhraseSource: AnyObject {
    /// Cached samples for this exact text, or nil.
    func samples(for text: String) -> [Float]?
    /// Make the speech now, for text that is not cached. Not time critical.
    func speakLive(_ text: String, completion: @escaping ([Float]?) -> Void)
}

/// Plays what the core announces, through one `AudioSink`, and reports
/// `done` only after the sound was heard to the end. It never reorders: the
/// core decides what comes next, and an announcement that arrives while one
/// is playing is an interruption (design.md section 6.2).
final class AnnouncementPlayer {
    /// Q20: tone and speech start together. If Tim or Carol find that
    /// unintelligible, the fallback is tone then speech: change this one value.
    static let toneAndSpeechTogether = true

    private let sink: AudioSink
    private let phrases: PhraseSource
    private let done: (UInt64) -> Void
    private let probe: LatencyProbe?
    private let lock = NSLock()
    private var generation = 0
    /// The announcement being played, so a restart of the engine can play it
    /// again, and `cut` the one a flush stopped.
    private var current: AnnouncementInfo?
    private var cut: AnnouncementInfo?
    private var toneLevel: Float = 1
    private var speechLevel: Float = 1
    private var gainTones: [Int: [Float]] = [:]
    private var tones: [Int32: [Float]] = [:]

    init(sink: AudioSink, phrases: PhraseSource, done: @escaping (UInt64) -> Void, probe: LatencyProbe? = nil) {
        self.probe = probe
        self.sink = sink
        self.phrases = phrases
        self.done = done
        // Buffers are made once, so playing one starts at once.
        for tone in 1...Int32(AV_TONE_OUTPUT_RESUMED) where tone != AV_TONE_GAIN_HOST && tone != AV_TONE_GAIN_GUEST {
            tones[tone] = ToneBank.samples(tone: tone)
        }
    }

    /// The volume sliders, 0 to 1. The top is the safe cap: the buffers are
    /// already at the cap, so a level can only make them quieter.
    func setLevels(tone: Float, speech: Float) {
        lock.lock(); toneLevel = min(max(tone, 0), 1); speechLevel = min(max(speech, 0), 1); lock.unlock()
    }

    private func scaled(_ samples: [Float], _ level: Float) -> [Float] {
        level >= 1 || samples.isEmpty ? samples : samples.map { $0 * level }
    }

    /// The one place that hands sound to the sink, with the volumes applied.
    private func output(tone: [Float], speech: [Float], completion: @escaping () -> Void) {
        lock.lock(); let t = toneLevel, s = speechLevel; lock.unlock()
        sink.play(tone: scaled(tone, t), speech: scaled(speech, s), completion: completion)
    }

    private func toneSamples(_ a: AnnouncementInfo) -> [Float] {
        if a.tone == AV_TONE_GAIN_HOST || a.tone == AV_TONE_GAIN_GUEST {
            let db = ToneBank.gainFromText(a.text) ?? -1
            let key = Int(a.tone) * 100 + db
            lock.lock(); defer { lock.unlock() }
            if let hit = gainTones[key] { return hit }
            let made = ToneBank.samples(tone: a.tone, gainDb: db >= 0 ? db : nil)
            gainTones[key] = made
            return made
        }
        return tones[a.tone] ?? []
    }

    /// Cut the sound and forget anything waiting on live speech. Called when
    /// the output is lost or changed.
    func flush() {
        lock.lock(); generation += 1; cut = current; current = nil; lock.unlock()
        sink.cancelPlayback()
    }

    /// Stop the sound now and release the core's queue, so the next
    /// announcement is not held back. Nothing is played again.
    func stopSound() {
        lock.lock(); generation += 1; let stopped = current; current = nil; cut = nil; lock.unlock()
        sink.cancelPlayback()
        if let stopped { done(stopped.id) }
    }

    /// The engine restarted on the same output after a flush: play the
    /// announcement that was cut, so the core's queue is released as soon as
    /// it is heard and not after the 30 second limit.
    func replayCut() {
        lock.lock(); let again = cut; cut = nil; lock.unlock()
        if let again { handle(again) }
    }

    /// The "Test voice" button: speak this text in the chosen voice on the
    /// chosen output. Not an announcement: the core is not told. Nothing
    /// plays with no output, or while a real announcement is playing.
    func preview(_ text: String) {
        lock.lock(); let busy = current != nil; let mine = generation; lock.unlock()
        guard sink.isRunning, !busy else { return }
        phrases.speakLive(text) { [weak self] samples in
            guard let self, self.isCurrent(mine), self.sink.isRunning, let samples, !samples.isEmpty else { return }
            self.output(tone: [], speech: samples) {}
        }
    }

    /// Called on the core queue for each announcement.
    func handle(_ a: AnnouncementInfo) {
        // No output, no sound, and no call into the sink at all.
        guard sink.isRunning else { return }
        probe?.begin()
        lock.lock(); generation += 1; let mine = generation; current = a; cut = nil; lock.unlock()
        // The core only hands over a new announcement while one plays when
        // it is an interruption, so the old one is cut and not reported done.
        sink.cancelPlayback()
        let tone = toneSamples(a)
        let text = a.text
        if text.isEmpty {
            if tone.isEmpty { done(a.id); return }
            output(tone: tone, speech: []) { [weak self] in self?.finish(a.id, mine) }
            return
        }
        if let cached = phrases.samples(for: text) {
            play(tone: tone, speech: cached, id: a.id, mine: mine)
            return
        }
        // Not cached yet: the tone plays now, the speech is made live and
        // follows through the same engine.
        if tone.isEmpty {
            speakLive(a, mine)
        } else {
            output(tone: tone, speech: []) { [weak self] in self?.speakLive(a, mine) }
        }
    }

    private func play(tone: [Float], speech: [Float], id: UInt64, mine: Int) {
        if AnnouncementPlayer.toneAndSpeechTogether {
            output(tone: tone, speech: speech) { [weak self] in self?.finish(id, mine) }
        } else {
            output(tone: tone, speech: []) { [weak self] in
                guard let self, self.isCurrent(mine) else { return }
                self.output(tone: [], speech: speech) { [weak self] in self?.finish(id, mine) }
            }
        }
    }

    private func speakLive(_ a: AnnouncementInfo, _ mine: Int) {
        phrases.speakLive(a.text) { [weak self] samples in
            guard let self, self.isCurrent(mine), self.sink.isRunning else { return }
            guard let samples, !samples.isEmpty else {
                // Speech could not be made. Release the queue, except for the
                // untested-firmware notice, which must only be done once heard.
                if !a.untestedNotice { self.finish(a.id, mine) }
                return
            }
            self.output(tone: [], speech: samples) { [weak self] in self?.finish(a.id, mine) }
        }
    }

    private func isCurrent(_ mine: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == mine
    }

    private func finish(_ id: UInt64, _ mine: Int) {
        lock.lock()
        guard generation == mine else { lock.unlock(); return }
        current = nil
        lock.unlock()
        done(id)
    }
}
