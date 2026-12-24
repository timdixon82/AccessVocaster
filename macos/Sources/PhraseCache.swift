import Foundation
import CryptoKit

/// The whole phrases that are rendered ahead of time (design.md section 7,
/// architecture section 5). The text must equal what the core sends, because
/// the text is the lookup key; a text that is not here is spoken live.
enum PhraseCatalog {
    private static let mics = ["Host", "Guest"]

    /// In render order: mute and live first, then connection, then the rest.
    static var texts: [String] {
        var out: [String] = []
        for mic in mics { out.append("\(mic) muted."); out.append("\(mic) live.") }
        for mic in mics { out.append("\(mic) state unknown.") }
        // "Vocaster connected. Host muted. Guest live." for each combination.
        for host in ["muted", "live", "state unknown"] {
            for guest in ["muted", "live", "state unknown"] {
                out.append("Vocaster connected. Host \(host). Guest \(guest).")
            }
        }
        out += ["Vocaster disconnected. Microphone state unknown.",
                "Vocaster Hub is using the device. Trying again.",
                "Reader restarted.",
                "Announcements resumed."]
        for mic in mics { out.append("\(mic) selected.") }
        for mic in mics {
            out.append("\(mic) Enhance is on.")
            out.append("\(mic) Enhance is off.")
            out.append("\(mic) 48 volt phantom power is on.")
            out.append("\(mic) 48 volt phantom power is off.")
            out.append("\(mic) Auto Gain started.")
            out.append("\(mic) Auto Gain finished.")
        }
        // Gain 0 to 70 decibels for each microphone (capability table: Max 70).
        for mic in mics { for db in 0...70 { out.append("\(mic) gain \(db) decibels.") } }
        out += ["This is a test announcement.", "Ready.", "Bluetooth power on.", "Bluetooth power off."]
        for v in 0...30 { out.append("Bluetooth volume \(v) of 30.") }
        return out
    }
}

/// What decides whether a stored phrase is still right: change any part and
/// the cache is built again.
struct CacheKey: Equatable {
    var voice: String
    var rate: Float
    var language: String
    var appVersion: String

    var folderName: String {
        let text = "\(voice)|\(rate)|\(language)|\(appVersion)"
        return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// Turns text into 48 kHz mono samples. Never plays anything.
protocol Synthesiser: AnyObject {
    /// Calls `completion` once, on any queue.
    func render(_ text: String, key: CacheKey, completion: @escaping (Result<[Float], Error>) -> Void)
}

/// Speech held per user, on the user's own Mac. Built at first run and when
/// the voice, rate, language or app version changes. Never committed, never
/// in the app bundle, no personal data.
final class PhraseCache {
    let key: CacheKey
    let directory: URL
    private let root: URL
    private let synth: Synthesiser
    private let fallback: Synthesiser?
    private let maxBytes: Int
    private let files = FileManager.default
    private let lock = NSLock()
    private var memory: [String: [Float]] = [:]
    private var building = false
    private var cancelled = false
    private(set) var usedFallback = false
    /// After this many failures in a row the write route is given up for the
    /// rest of the build, so a voice that never answers costs a few
    /// timeouts and not one per phrase.
    static let giveUpAfter = 2
    private var primaryFailures = 0
    /// Mute and live phrases stay in memory: they must never wait for a disk.
    private let pinned: Set<String>

    init(root: URL, key: CacheKey, synth: Synthesiser, fallback: Synthesiser? = nil,
         maxBytes: Int = 64 * 1024 * 1024) {
        self.root = root
        self.key = key
        self.directory = root.appendingPathComponent(key.folderName, isDirectory: true)
        self.synth = synth
        self.fallback = fallback
        self.maxBytes = maxBytes
        self.pinned = Set(PhraseCatalog.texts.prefix(4))
    }

    /// Stop building after the phrase in hand. Used when the voice or rate
    /// changes and a new cache takes over.
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    var isBuilding: Bool { lock.lock(); defer { lock.unlock() }; return building }

    /// Make the folder (0700) and remove every folder made for another key.
    func prepare() throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for other in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where other.lastPathComponent != key.folderName && other.hasDirectoryPath {
            try? files.removeItem(at: other)
        }
    }

    /// A stored phrase is a second or two of speech. Anything larger is
    /// corrupt or tampered with and is ignored (spoken live instead).
    static let maxFileBytes = 4 * 1024 * 1024

    func file(for text: String) -> URL {
        let name = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".pcm")
    }

    /// The samples for a text, or nil when it is not ready. Memory first.
    func samples(for text: String) -> [Float]? {
        lock.lock()
        if let hit = memory[text] { lock.unlock(); return hit }
        lock.unlock()
        let url = file(for: text)
        let size = (try? files.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size > 0, size <= PhraseCache.maxFileBytes,
              let data = try? Data(contentsOf: url), data.count % 2 == 0, !data.isEmpty else { return nil }
        // Held at the tone peak, so a tampered file cannot play at full scale.
        let samples = PhraseCache.decode(data).map { min(max($0, -ToneBank.peakCap), ToneBank.peakCap) }
        if pinned.contains(text) { lock.lock(); memory[text] = samples; lock.unlock() }
        return samples
    }

    /// Delete the stored phrases of this cache, and nothing else. Only
    /// regular files ending in .pcm directly inside the cache folder are
    /// removed. Links, other files, other folders and the folder itself stay,
    /// and the folder is skipped if it is a link. Returns how many went.
    @discardableResult
    func clear() -> Int {
        lock.lock(); memory = [:]; lock.unlock()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        guard let folder = try? directory.resourceValues(forKeys: keys), folder.isSymbolicLink != true, folder.isDirectory == true,
              let items = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var removed = 0
        for url in items where url.pathExtension == "pcm" {
            guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true, v.isRegularFile == true else { continue }
            if (try? files.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    func isReady(_ text: String) -> Bool { files.fileExists(atPath: file(for: text).path) }

    /// Render the missing phrases one at a time, in order, on `queue`. Calls
    /// `done` when finished. Safe to call again: ready phrases are skipped.
    func build(texts: [String] = PhraseCatalog.texts, on queue: DispatchQueue, done: @escaping () -> Void = {}) {
        lock.lock()
        if building { lock.unlock(); return }
        building = true
        lock.unlock()
        var remaining = texts.filter { !isReady($0) }[...]
        func next() {
            lock.lock(); let stop = cancelled; if stop { building = false }; lock.unlock()
            // A cancelled build (the voice or rate changed) stops quietly and does not call `done`.
            if stop { return }
            guard let text = remaining.popFirst() else {
                lock.lock(); building = false; lock.unlock()
                done()
                return
            }
            render(text) { [weak self] samples in
                if let self, let samples { self.store(samples, for: text) }
                queue.async { next() }
            }
        }
        queue.async { next() }
    }

    /// Try the main synthesiser, then the fallback. A phrase that cannot be
    /// made is skipped; it is spoken live instead.
    private func render(_ text: String, then finish: @escaping ([Float]?) -> Void) {
        lock.lock(); let skipPrimary = fallback != nil && primaryFailures >= PhraseCache.giveUpAfter; lock.unlock()
        let useFallback: () -> Void = { [weak self] in
            guard let self, let fallback = self.fallback else { finish(nil); return }
            fallback.render(text, key: self.key) { second in
                if case .success(let s) = second, !s.isEmpty {
                    self.lock.lock(); self.usedFallback = true; self.lock.unlock()
                    finish(s)
                } else { finish(nil) }
            }
        }
        if skipPrimary { useFallback(); return }
        synth.render(text, key: key) { [weak self] result in
            if case .success(let s) = result, !s.isEmpty {
                self?.lock.lock(); self?.primaryFailures = 0; self?.lock.unlock()
                finish(s)
                return
            }
            self?.lock.lock(); self?.primaryFailures += 1; self?.lock.unlock()
            useFallback()
        }
    }

    private func store(_ samples: [Float], for text: String) {
        let data = PhraseCache.encode(PhraseCache.normalised(samples))
        let url = file(for: text)
        do {
            try data.write(to: url, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { return }
        evictIfNeeded()
    }

    /// Delete the oldest files until the folder fits the limit.
    func evictIfNeeded() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard var items = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        func value(_ u: URL) -> (Date, Int) {
            let v = try? u.resourceValues(forKeys: Set(keys))
            return (v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0)
        }
        var total = items.reduce(0) { $0 + value($1).1 }
        items.sort { value($0).0 < value($1).0 }
        while total > maxBytes, let oldest = items.first {
            total -= value(oldest).1
            try? files.removeItem(at: oldest)
            items.removeFirst()
        }
    }

    /// Scale to the same peak as the tones so speech and tone sit together.
    static func normalised(_ s: [Float]) -> [Float] {
        let peak = s.reduce(0) { max($0, abs($1)) }
        guard peak > 0 else { return s }
        let scale = ToneBank.peakCap / peak
        return s.map { $0 * scale }
    }

    /// 16 bit little endian on disk: half the size of 32 bit float.
    static func encode(_ s: [Float]) -> Data {
        var out = Data(capacity: s.count * 2)
        for x in s {
            let v = Int16((min(max(x, -1), 1) * 32767).rounded())
            out.append(UInt8(truncatingIfNeeded: v))
            out.append(UInt8(truncatingIfNeeded: v >> 8))
        }
        return out
    }

    static func decode(_ d: Data) -> [Float] {
        let bytes = [UInt8](d)
        return stride(from: 0, to: bytes.count - 1, by: 2).map {
            Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32767
        }
    }
}
