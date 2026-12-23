import AVFoundation
import Foundation

/// The cache plus live synthesis, as the player sees them. Built once at
/// launch. The cache holds speech made on this Mac for this user, in the
/// user's Caches folder.
final class SpeechService: PhraseSource {
    let cache: PhraseCache
    private let live: Synthesiser
    private let liveFallback: Synthesiser?
    private let queue = DispatchQueue(label: "org.accessvocaster.speech.build", qos: .utility)

    init(cache: PhraseCache, live: Synthesiser, liveFallback: Synthesiser? = nil) {
        self.cache = cache
        self.live = live
        self.liveFallback = liveFallback
    }

    /// The real service: the user's Caches folder, the system voice and rate.
    static func standard(appVersion: String) -> SpeechService? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let base = caches.appendingPathComponent("org.accessvocaster.app", isDirectory: true)
        let root = base.appendingPathComponent("phrases", isDirectory: true)
        let key = CacheKey(voice: "", rate: AVSpeechUtteranceDefaultSpeechRate,
                           language: AVSpeechSynthesisVoice.currentLanguageCode(), appVersion: appVersion)
        let scratch = base.appendingPathComponent("scratch", isDirectory: true)
        let cache = PhraseCache(root: root, key: key, synth: WriteSynthesiser(), fallback: SayFileSynthesiser(scratch: scratch))
        return SpeechService(cache: cache, live: WriteSynthesiser(), liveFallback: SayFileSynthesiser(scratch: scratch))
    }

    /// Make the folder and render what is missing, off the announcement path.
    func startBuilding(finished: @escaping () -> Void = {}) {
        queue.async {
            do { try self.cache.prepare() } catch { return }
            self.cache.build(on: self.queue, done: finished)
        }
    }

    func samples(for text: String) -> [Float]? { cache.samples(for: text) }

    func speakLive(_ text: String, completion: @escaping ([Float]?) -> Void) {
        // The write route first; if it gives nothing, the say route (to a file, never aloud).
        live.render(text, key: cache.key) { [liveFallback, cache] result in
            if case .success(let s) = result, !s.isEmpty { completion(PhraseCache.normalised(s)); return }
            guard let liveFallback else { completion(nil); return }
            liveFallback.render(text, key: cache.key) { second in
                if case .success(let s) = second, !s.isEmpty { completion(PhraseCache.normalised(s)) } else { completion(nil) }
            }
        }
    }
}
