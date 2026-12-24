import AVFoundation
import Foundation

/// The cache plus live synthesis, as the player sees them. Built once at
/// launch. The cache holds speech made on this Mac for this user, in the
/// user's Caches folder.
final class SpeechService: PhraseSource {
    private let lock = NSLock()
    private var current: PhraseCache
    private let live: Synthesiser
    private let liveFallback: Synthesiser?
    private let makeCache: ((CacheKey) -> PhraseCache)?
    private let queue = DispatchQueue(label: "org.accessvocaster.speech.build", qos: .utility)
    private var finishedBuilding: () -> Void = {}
    private var rebuilding = false

    var cache: PhraseCache { lock.lock(); defer { lock.unlock() }; return current }

    init(cache: PhraseCache, live: Synthesiser, liveFallback: Synthesiser? = nil,
         makeCache: ((CacheKey) -> PhraseCache)? = nil) {
        self.current = cache
        self.live = live
        self.liveFallback = liveFallback
        self.makeCache = makeCache
    }

    /// The real service: the user's Caches folder, the chosen voice and rate.
    /// Voice is a system voice identifier, empty for the system default.
    /// `ratePercent` 100 is the system's normal rate.
    static func standard(appVersion: String, voice: String = "", ratePercent: Int = 100) -> SpeechService? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let base = caches.appendingPathComponent("org.accessvocaster.app", isDirectory: true)
        let root = base.appendingPathComponent("phrases", isDirectory: true)
        let scratch = base.appendingPathComponent("scratch", isDirectory: true)
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        func make(_ key: CacheKey) -> PhraseCache {
            PhraseCache(root: root, key: key, synth: WriteSynthesiser(), fallback: SayFileSynthesiser(scratch: scratch))
        }
        let key = CacheKey(voice: voice, rate: AppSettings.speechRate(percent: ratePercent), language: language, appVersion: appVersion)
        return SpeechService(cache: make(key), live: WriteSynthesiser(), liveFallback: SayFileSynthesiser(scratch: scratch), makeCache: make)
    }

    /// The voice or rate changed. Live speech uses the new key at once and
    /// the phrases are rendered again in the background. Returns false when
    /// nothing changed.
    @discardableResult
    func configure(voice: String, ratePercent: Int) -> Bool {
        guard let makeCache else { return false }
        lock.lock()
        var key = current.key
        key.voice = voice
        key.rate = AppSettings.speechRate(percent: ratePercent)
        guard key != current.key else { lock.unlock(); return false }
        let old = current
        let next = makeCache(key)
        current = next
        rebuilding = false
        let finished = finishedBuilding
        lock.unlock()
        old.cancel()
        queue.async {
            do { try next.prepare() } catch { return }
            next.build(on: self.queue, done: finished)
        }
        return true
    }

    /// Make the folder and render what is missing, off the announcement path.
    func startBuilding(finished: @escaping () -> Void = {}) {
        lock.lock(); finishedBuilding = finished; let cache = current; lock.unlock()
        queue.async {
            do { try cache.prepare() } catch { return }
            cache.build(on: self.queue, done: finished)
        }
    }

    /// Delete the stored phrases and render them all again. False, and
    /// nothing done, while a build is already running. `finished` is called
    /// once, on the build queue, when the rebuild is complete or could not
    /// start. A voice or rate change during the rebuild ends it quietly
    /// (the new build takes over) and `finished` is not called.
    @discardableResult
    func clearAndRebuild(finished: @escaping () -> Void) -> Bool {
        lock.lock()
        if rebuilding || current.isBuilding { lock.unlock(); return false }
        rebuilding = true
        let cache = current
        lock.unlock()
        let end = { [weak self] in
            guard let self else { return }
            self.lock.lock(); let mine = self.current === cache; if mine { self.rebuilding = false }; self.lock.unlock()
            if mine { finished() }
        }
        queue.async {
            if cache.isBuilding { end(); return }
            cache.clear()
            do { try cache.prepare() } catch { end(); return }
            cache.build(on: self.queue, done: end)
        }
        return true
    }

    func samples(for text: String) -> [Float]? { cache.samples(for: text) }

    func speakLive(_ text: String, completion: @escaping ([Float]?) -> Void) {
        let key = cache.key
        // The write route first; if it gives nothing, the say route (to a file, never aloud).
        live.render(text, key: key) { [liveFallback] result in
            if case .success(let s) = result, !s.isEmpty { completion(PhraseCache.normalised(s)); return }
            guard let liveFallback else { completion(nil); return }
            liveFallback.render(text, key: key) { second in
                if case .success(let s) = second, !s.isEmpty { completion(PhraseCache.normalised(s)) } else { completion(nil) }
            }
        }
    }
}
