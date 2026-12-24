import Foundation

// A tiny test runner: no XCTest, so it builds with plain swiftc on any runner.
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAIL (line \(line)): \(what)") }
}
func same<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
    if got != want { failures += 1; print("FAIL (line \(line)): \(what)\n  got:  \(got)\n  want: \(want)") }
}

func status(_ kind: StatusKind, mute: [MuteState] = [.unknown, .unknown], selection: Int? = nil, firmware: String? = nil) -> CoreStatus {
    CoreStatus(kind: kind, mute: mute, gain: [nil, nil], selection: selection, untestedFirmware: firmware)
}

// MARK: status text (design.md sections 2 and 9, exact words)

same(StatusText.label(status(.noOutput)), "AccessVocaster, no output.", "label: no output")
same(StatusText.label(status(.outputLost)), "AccessVocaster, output lost.", "label: output lost")
same(StatusText.label(status(.notConnected)), "AccessVocaster, not connected.", "label: not connected")
same(StatusText.label(status(.running, mute: [.muted, .live])), "AccessVocaster, Host muted, Guest live.", "label: Host muted")
same(StatusText.label(status(.running, mute: [.live, .live])), "AccessVocaster, Host live, Guest live.", "label: all live")
same(StatusText.label(status(.running, mute: [.unknown, .live])), "AccessVocaster, Host state unknown, Guest live.", "label: unknown never reads as live")
same(StatusText.label(status(.paused)), "AccessVocaster, paused.", "label: paused")
same(StatusText.label(status(.busy)), "AccessVocaster, Vocaster Hub is using the device.", "label: busy")
same(StatusText.label(status(.running, mute: [.live, .live], firmware: "1770")), "AccessVocaster, Host live, Guest live. Firmware 1770 untested.", "label: untested firmware")
same(StatusText.label(.failed), "AccessVocaster, internal error. Microphone state unknown.", "label: failed")

same(StatusText.statusLine(status(.running, mute: [.muted, .live], selection: 0)), "Host muted. Guest live. Selected: Host.", "line: running")
same(StatusText.statusLine(status(.running, mute: [.live, .muted])), "Host live. Guest muted.", "line: no selection known")
same(StatusText.statusLine(status(.notConnected)), "Vocaster not connected. Microphone state unknown.", "line: not connected")
same(StatusText.statusLine(status(.noOutput)), "No output chosen. Announcements are silent.", "line: no output")
same(StatusText.statusLine(status(.outputLost)), "Output lost. Announcements stopped.", "line: output lost")
same(StatusText.statusLine(status(.busy)), "Vocaster Hub is using the device. Close Hub to let AccessVocaster read.", "line: busy")
same(StatusText.statusLine(status(.paused)), "Paused.", "line: paused")
same(StatusText.statusLine(.failed), "AccessVocaster, internal error. Microphone state unknown.", "line: failed")
same(StatusText.firmwareLine(status(.running, firmware: "1770")), "Firmware 1770 has not been tested. Only checked controls are announced.", "firmware line")
same(StatusText.firmwareLine(status(.running)), nil, "no firmware line when tested")
same(StatusText.firmwareLine(status(.notConnected, firmware: "1770")), nil, "no firmware line when not connected")

// MARK: settings store

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("av-tests-\(UUID().uuidString)", isDirectory: true)
defer { try? FileManager.default.removeItem(at: tmp) }
let store = SettingsStore(directory: tmp.appendingPathComponent("AccessVocaster", isDirectory: true))
same(store.load(), nil, "no file yet")
do {
    try store.save("{\"version\":1}")
    try store.save("{\"version\":1,\"speech\":false}")
    same(store.load(), "{\"version\":1,\"speech\":false}", "round trip, second save replaces the first")
    let mode = (try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as? Int) ?? -1
    same(mode & 0o777, 0o600, "file mode is 0600")
    let folderMode = (try FileManager.default.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as? Int) ?? -1
    same(folderMode & 0o777, 0o700, "folder mode is 0700")
    let left = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
    same(left, ["settings.json"], "no temporary file is left behind")
    try Data(repeating: 0x61, count: SettingsStore.maxBytes + 1).write(to: store.file)
    same(store.load(), nil, "an oversize file is ignored")
} catch {
    check(false, "settings store threw \(error)")
}

// MARK: the bridge to the Rust core (no reader exists outside an app bundle)

final class RecordingSink: AnnouncementSink {
    let lock = NSLock()
    var shown: [AnnouncementInfo] = []
    let signal = DispatchSemaphore(value: 0)
    func show(_ a: AnnouncementInfo) { lock.lock(); shown.append(a); lock.unlock(); signal.signal() }
}

func waitFor(_ what: String, seconds: Double = 5, line: Int = #line, _ condition: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if condition() { return }; Thread.sleep(forTimeInterval: 0.01) }
    failures += 1
    print("FAIL (line \(line)): timed out waiting for \(what)")
}

check(av_abi_version() == AV_ABI_VERSION, "the library and the header agree on the interface version")

let sink = RecordingSink()
let callbacks = DispatchQueue(label: "test.callbacks")
let bridgeStore = SettingsStore(directory: tmp.appendingPathComponent("bridge", isDirectory: true))
try? bridgeStore.save("this is not settings")
let bridge = CoreBridge(store: bridgeStore, sink: sink, callbackQueue: callbacks)
let statusLock = NSLock()
var latest: CoreStatus?
bridge.onStatus = { statusLock.lock(); latest = $0; statusLock.unlock() }
var seenProblems: [Problem] = []
bridge.onProblems = { statusLock.lock(); seenProblems = $0; statusLock.unlock() }
func currentProblems() -> [Problem] { statusLock.lock(); defer { statusLock.unlock() }; return seenProblems }
func currentStatus() -> CoreStatus? { statusLock.lock(); defer { statusLock.unlock() }; return latest }
do {
    try bridge.start(initialOutput: Int32(AV_OUTPUT_AVAILABLE))
    waitFor("first status") { currentStatus() != nil }
    waitFor("refused settings reported") { currentProblems().contains(.settingsRefused) }
    same(currentStatus()?.kind, .notConnected, "outside a bundle the reader cannot start, so: not connected")
    same(currentStatus().map(StatusText.statusLine), "Vocaster not connected. Microphone state unknown.", "status line text")

    bridge.requestStatusSpeech()
    _ = sink.signal.wait(timeout: .now() + 5)
    sink.lock.lock(); let first = sink.shown.first; sink.lock.unlock()
    check(first?.text.hasPrefix("Vocaster not connected") == true, "the announcement text reaches the sink, copied")

    bridge.sleep()
    waitFor("paused") { currentStatus()?.kind == .paused }
    bridge.wake()
    waitFor("not connected again") { currentStatus()?.kind == .notConnected }

    same(bridge.applySettings("{\"reminder_seconds\":4}"), 3, "the core refuses an out of range value")
    same(bridge.applySettings("{\"reminder_seconds\":60}"), 0, "the core accepts a good value")
    waitFor("settings written") { bridgeStore.load()?.contains("\"reminder_seconds\":60") == true }
} catch {
    check(false, "the bridge did not start: \(error)")
}
bridge.shutdown()
bridge.shutdown()
check(true, "shutting down twice is safe")

// MARK: no silent failures

func startProblems(_ b: CoreBridge) -> [Problem] {
    let lock = NSLock()
    var got: [Problem] = []
    b.onProblems = { lock.lock(); got = $0; lock.unlock() }
    return { () -> [Problem] in
        do { try b.start() } catch {}
        waitFor("problems") { lock.lock(); defer { lock.unlock() }; return !got.isEmpty }
        lock.lock(); defer { lock.unlock() }; return got
    }()
}

let mismatch = CoreBridge(store: nil, sink: nil, callbackQueue: callbacks, abiVersion: { AV_ABI_VERSION + 1 })
var mismatchError: CoreBridge.StartError?
do { try mismatch.start() } catch let e as CoreBridge.StartError { mismatchError = e } catch {}
same(mismatchError, .versionMismatch, "a version mismatch refuses to start")
same(startProblems(CoreBridge(store: nil, sink: nil, callbackQueue: callbacks, abiVersion: { 0 })), [.versionMismatch], "a version mismatch is reported")

let noCore = CoreBridge(store: nil, sink: nil, callbackQueue: callbacks, makeCore: { nil })
var noCoreError: CoreBridge.StartError?
do { try noCore.start() } catch let e as CoreBridge.StartError { noCoreError = e } catch {}
same(noCoreError, .noCore, "a core that cannot be made refuses to start")
same(startProblems(CoreBridge(store: nil, sink: nil, callbackQueue: callbacks, makeCore: { nil })), [.noCore], "a failed start is reported")

// A folder that cannot be made, because a plain file sits where it should go.
let blocker = tmp.appendingPathComponent("blocker")
try? Data("x".utf8).write(to: blocker)
let brokenStore = SettingsStore(directory: blocker.appendingPathComponent("inside", isDirectory: true))
let saver = CoreBridge(store: brokenStore, sink: nil, callbackQueue: callbacks)
let saverLock = NSLock()
var saverProblems: [Problem] = []
saver.onProblems = { saverLock.lock(); saverProblems = $0; saverLock.unlock() }
do {
    try saver.start()
    same(saver.applySettings("{\"reminder_seconds\":60}"), 0, "the core accepts the value")
    waitFor("save failure reported") { saverLock.lock(); defer { saverLock.unlock() }; return saverProblems.contains(.saveFailed) }
} catch {
    check(false, "the save-failure bridge did not start: \(error)")
}
saver.shutdown()

check(StatusText.problemLine(.saveFailed).hasPrefix("Settings could not be saved."), "save failure text, state first")
check(StatusText.speakStatusItemTitle(started: false).contains("unavailable"), "the speak item says why it cannot speak")
same(StatusText.speakStatusItemTitle(started: true), "Speak status", "the speak item after a good start")

// The untested firmware notice is not marked done until it is spoken.
func announcement(notice: Bool) -> AnnouncementInfo { AnnouncementInfo(id: 1, text: "t", phraseKey: "", untestedNotice: notice) }
check(!CoreBridge.completesAtOnce(announcement(notice: true)), "the untested notice is not done at once")
check(CoreBridge.completesAtOnce(announcement(notice: false)), "a plain announcement is done at once")


// MARK: poll failure text (4a debt)

let pollLock = NSLock()
var pollProblems: [Problem] = []
let pollBridge = CoreBridge(store: nil, sink: nil, callbackQueue: callbacks, pollCore: { _, _ in AV_ERR_FAILED })
pollBridge.onProblems = { pollLock.lock(); pollProblems = $0; pollLock.unlock() }
do {
    try pollBridge.start(initialOutput: Int32(AV_OUTPUT_AVAILABLE))
    waitFor("poll failure reported") { pollLock.lock(); defer { pollLock.unlock() }; return !pollProblems.isEmpty }
    Thread.sleep(forTimeInterval: 0.2)
    pollLock.lock(); let seen = pollProblems; pollLock.unlock()
    same(seen, [.pollFailed], "a failing poll is reported once, not again on every poll")
} catch { check(false, "the poll-failure bridge did not start: \(error)") }
pollBridge.shutdown()
same(StatusText.problemLine(.pollFailed), "AccessVocaster stopped checking the Vocaster. Quit and open it again.", "poll failure text")

// MARK: tones (design.md section 6.1 and 6.2)

func hz(_ s: ArraySlice<Float>) -> Double {
    var crossings = 0
    var previous: Float = 0
    for x in s { if previous <= 0 && x > 0 { crossings += 1 }; previous = x }
    return Double(crossings) / (Double(s.count) / Double(ToneBank.sampleRate))
}

for tone in 1...Int32(AV_TONE_OUTPUT_RESUMED) {
    let s = ToneBank.samples(tone: tone, gainDb: 30)
    let ms = s.count * 1000 / ToneBank.sampleRate
    let limit = tone == Int32(AV_TONE_REMINDER) ? 300 : 200
    check(ms > 0 && ms < limit, "tone \(tone) is \(ms) ms, under \(limit)")
    let peak = s.reduce(0) { max($0, abs($1)) }
    check(peak <= ToneBank.peakCap + 1e-6, "tone \(tone) peak \(peak) is under minus 3 dBFS")
    check(peak > 0.3, "tone \(tone) is audible")
    check(abs(s.first ?? 1) < 1e-6 && abs(s.last ?? 1) < 1e-6, "tone \(tone) starts and ends at zero (fades)")
    for note in ToneBank.pattern(tone: tone, gainDb: 30) where note.hz > 0 {
        check(note.hz >= 300 && note.hz <= 1000, "tone \(tone) note \(note.hz) Hz is inside 300 to 1000")
    }
}
check(ToneBank.samples(tone: 99).isEmpty, "an unknown tone is silent")

let muted = ToneBank.pattern(tone: Int32(AV_TONE_MUTED), gainDb: nil)
let unmuted = ToneBank.pattern(tone: Int32(AV_TONE_UNMUTED), gainDb: nil)
same(muted.map { $0.hz }, [880, 587], "mute falls")
same(unmuted.map { $0.hz }, [587, 880], "unmute rises")
same(muted.map { $0.level }, unmuted.map { $0.level }, "mute and unmute differ by pitch pattern, not level")
let muteSamples = ToneBank.samples(tone: Int32(AV_TONE_MUTED))
let firstNote = muteSamples[300..<2_700]
check(abs(hz(firstNote) - 880) < 20, "the first mute note measures about 880 Hz, got \(hz(firstNote))")
let secondNote = muteSamples[3_180..<5_500]
check(abs(hz(secondNote) - 587) < 20, "the second mute note measures about 587 Hz, got \(hz(secondNote))")
same(ToneBank.gainHz(0), 500, "gain 0 is 500 Hz")
same(ToneBank.gainHz(70), 900, "gain 70 is 900 Hz")
check(ToneBank.gainHz(20) < ToneBank.gainHz(21), "the pitch follows the gain")
same(ToneBank.gainFromText("Host gain 24 decibels."), 24, "gain read from the text")
same(ToneBank.gainFromText("Host muted."), nil, "no gain in other text")
check(ToneBank.samples(tone: Int32(AV_TONE_GAIN_GUEST), gainDb: 10).count > ToneBank.samples(tone: Int32(AV_TONE_GAIN_HOST), gainDb: 10).count, "Guest gain has a second pulse")
check(ToneBank.samples(tone: Int32(AV_TONE_MUTED), volume: 0.5).reduce(0, { max($0, abs($1)) }) < ToneBank.peakCap * 0.51, "volume scales below the cap")
check(ToneBank.samples(tone: Int32(AV_TONE_MUTED), volume: 9).reduce(0, { max($0, abs($1)) }) <= ToneBank.peakCap + 1e-6, "volume above the top is held at the cap")

// MARK: phrase catalog

let catalog = PhraseCatalog.texts
same(Array(catalog.prefix(4)), ["Host muted.", "Host live.", "Guest muted.", "Guest live."], "mute and live render first")
check(catalog.contains("Vocaster connected. Host muted. Guest live."), "connection phrases are cached")
check(catalog.contains("Host gain 0 decibels.") && catalog.contains("Guest gain 70 decibels."), "gain 0 to 70 for each microphone")
check(catalog.filter { $0.contains(" gain ") }.count == 142, "142 gain phrases")
same(Set(catalog).count, catalog.count, "every phrase is listed once")
check(catalog.count >= 200 && catalog.count <= 260, "about 210 phrases, got \(catalog.count)")
// The same texts the core sends (policy.rs tests pin the other side).
for text in ["Host muted.", "Guest live.", "Host gain 24 decibels.", "Host Enhance is on.", "Guest Enhance is off.", "Host Auto Gain started.",
             "Guest Auto Gain finished.", "Host selected.", "Reader restarted.", "Announcements resumed.",
             "Vocaster disconnected. Microphone state unknown.", "Vocaster Hub is using the device. Trying again."] {
    check(catalog.contains(text), "the core text \(text) is in the catalog")
}

// MARK: fakes for the audio tests

final class FakeDirectory: DeviceDirectory {
    var present: Set<String> = []
    func isPresent(uid: String) -> Bool { present.contains(uid) }
}

final class NullSink: AudioSink {
    var running = false
    var calls: [String] = []
    var starts: [String] = []
    var failStart = false
    var isRunning: Bool { running }
    struct Refused: Error {}
    func start(deviceUID: String) throws {
        if failStart { throw Refused() }
        starts.append(deviceUID); calls.append("start"); running = true
    }
    func stop() { calls.append("stop"); running = false }
    func cancelPlayback() { calls.append("cancel") }
    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void) {
        calls.append("play:\(tone.isEmpty ? 0 : 1)\(speech.isEmpty ? 0 : 1)")
        completions.append(completion)
    }
    var completions: [() -> Void] = []
}

// MARK: output safety

do {
    let sink = NullSink(), dir = FakeDirectory()
    var reported: [Int32] = [], flushed = 0, reasons: [String] = []
    let m = OutputManager(sink: sink, directory: dir, report: { reported.append($0) }, flush: { flushed += 1 }, failed: { reasons.append($0) })

    same(m.restore(uid: nil), Int32(AV_OUTPUT_NONE_CHOSEN), "nothing saved: none chosen")
    check(sink.starts.isEmpty && sink.calls.isEmpty, "no output chosen means no sink call")
    m.devicesChanged(); m.configurationChanged()
    check(sink.calls.isEmpty, "device events with no output chosen do nothing")

    dir.present = ["usb-1", "builtin"]
    m.choose("usb-1")
    same(sink.starts, ["usb-1"], "the engine starts on the chosen device")
    same(reported, [Int32(AV_OUTPUT_CHOSEN)], "choosing reports chosen, never available (so nothing says resumed)")
    check(sink.isRunning, "running after a choice")

    dir.present.remove("usb-1")
    m.devicesChanged()
    check(!sink.isRunning, "loss stops the engine")
    check(flushed >= 2, "loss flushes the queue")
    same(reported.last, Int32(AV_OUTPUT_LOST), "loss is reported")
    same(m.phase, .lost, "phase is lost")
    m.devicesChanged()
    same(reported.count, 2, "a second event while lost reports nothing new")

    dir.present.insert("builtin")
    m.devicesChanged()
    check(!sink.isRunning, "another device appearing does not start the lost one")
    dir.present.insert("usb-1")
    m.devicesChanged()
    check(sink.isRunning, "return restarts")
    same(sink.starts, ["usb-1", "usb-1"], "return starts on the same device only")
    same(reported.last, Int32(AV_OUTPUT_AVAILABLE), "return is reported as available")

    m.configurationChanged()
    same(sink.starts, ["usb-1", "usb-1", "usb-1"], "a configuration change rebuilds on the same device")
    check(!sink.starts.contains("builtin"), "the other device is never used")

    dir.present.remove("usb-1")
    m.configurationChanged()
    check(!sink.isRunning, "a configuration change with the device gone does not fall back to another")
    same(reported.last, Int32(AV_OUTPUT_LOST), "reported lost")

    m.choose("not-there")
    same(reported.last, Int32(AV_OUTPUT_LOST), "choosing a device that is absent reports lost")
    check(!sink.starts.contains("not-there"), "and never starts it")

    dir.present.insert("usb-1")
    sink.failStart = true
    m.choose("usb-1")
    same(reported.last, Int32(AV_OUTPUT_LOST), "an engine that will not start reports lost")
    check(reasons.count == 1, "and says why")
    sink.failStart = false

    m.choose(nil)
    same(reported.last, Int32(AV_OUTPUT_NONE_CHOSEN), "choosing none")
    check(!sink.isRunning && m.chosenUID == nil, "none stops the engine")
    check(sink.starts.allSatisfy { !$0.isEmpty }, "every start named a device")

    let sink2 = NullSink(), dir2 = FakeDirectory()
    dir2.present = ["a"]
    let m2 = OutputManager(sink: sink2, directory: dir2, report: { _ in }, flush: {})
    same(m2.restore(uid: "a"), Int32(AV_OUTPUT_AVAILABLE), "a saved output that is there starts at launch")
    same(sink2.starts, ["a"], "on that device")
    let sink3 = NullSink()
    let m3 = OutputManager(sink: sink3, directory: FakeDirectory(), report: { _ in }, flush: {})
    same(m3.restore(uid: "gone"), Int32(AV_OUTPUT_LOST), "a saved output that is missing at launch is lost")
    check(sink3.starts.isEmpty, "and nothing starts")
}

// The real sink refuses a device that does not exist, before any engine is made,
// so it can never fall back to another output. No sound is played here.
do {
    let real = EngineSink()
    var refused = false
    do { try real.start(deviceUID: "no-such-device-uid") } catch EngineSink.StartError.unknownDevice { refused = true } catch {}
    check(refused, "the real sink refuses an unknown device")
    check(!real.isRunning, "and does not run")
    check(!CoreAudioDirectory().isPresent(uid: "no-such-device-uid"), "an unknown device is not present")
    real.play(tone: [0.1], speech: [], completion: { check(false, "a stopped sink played") })
}

// MARK: speech cache

final class FakeSynth: Synthesiser {
    var calls: [String] = []
    var fail = false
    let lock = NSLock()
    func render(_ text: String, key: CacheKey, completion: @escaping (Result<[Float], Error>) -> Void) {
        lock.lock(); calls.append(text); lock.unlock()
        if fail { completion(.failure(SpeechError.noBuffers)); return }
        completion(.success((0..<4_800).map { Float(sin(Double($0) * 0.05)) * 0.2 }))
    }
}

func buildCache(_ cache: PhraseCache, texts: [String]) {
    let q = DispatchQueue(label: "test.build")
    let done = DispatchSemaphore(value: 0)
    try? cache.prepare()
    cache.build(texts: texts, on: q) { done.signal() }
    if done.wait(timeout: .now() + 10) == .timedOut { failures += 1; print("FAIL: cache build timed out") }
}

do {
    let root = tmp.appendingPathComponent("caches/phrases", isDirectory: true)
    let key = CacheKey(voice: "v", rate: 0.5, language: "en-GB", appVersion: "0.1.0")
    let synth = FakeSynth()
    let cache = PhraseCache(root: root, key: key, synth: synth)
    buildCache(cache, texts: PhraseCatalog.texts)
    same(Array(synth.calls.prefix(4)), ["Host muted.", "Host live.", "Guest muted.", "Guest live."], "render order: mute and live first")
    let connection = synth.calls.firstIndex(of: "Vocaster connected. Host muted. Guest muted.") ?? -1
    let firstGain = synth.calls.firstIndex(of: "Host gain 0 decibels.") ?? -1
    check(connection > 3 && connection < firstGain, "connection phrases come before the rest")
    same(synth.calls.count, PhraseCatalog.texts.count, "every phrase rendered once")
    check(!cache.isBuilding, "building is finished")
    let got = cache.samples(for: "Host live.")
    check((got?.count ?? 0) == 4_800, "a cached phrase reads back")
    check((got?.reduce(0) { max($0, abs($1)) } ?? 0) <= ToneBank.peakCap + 0.001, "speech is held at the same peak as the tones")
    check(cache.samples(for: "Never rendered.") == nil, "a phrase that is not cached is nil, so it is spoken live")

    // A second build skips what is ready.
    let again = FakeSynth()
    buildCache(PhraseCache(root: root, key: key, synth: again), texts: PhraseCatalog.texts)
    same(again.calls.count, 0, "nothing is rendered twice")

    // A new key (rate changed) rebuilds, and the old folder goes.
    let newKey = CacheKey(voice: "v", rate: 0.6, language: "en-GB", appVersion: "0.1.0")
    let third = FakeSynth()
    let rebuilt = PhraseCache(root: root, key: newKey, synth: third)
    buildCache(rebuilt, texts: ["Host live."])
    same(third.calls, ["Host live."], "a changed rate rebuilds")
    check(!FileManager.default.fileExists(atPath: cache.directory.path), "the folder for the old key is removed")
    same(Set([key.folderName, newKey.folderName]).count, 2, "voice, rate, language and version each change the key")
    check(CacheKey(voice: "w", rate: 0.5, language: "en-GB", appVersion: "0.1.0").folderName != key.folderName, "a changed voice changes the key")
    check(CacheKey(voice: "v", rate: 0.5, language: "en-US", appVersion: "0.1.0").folderName != key.folderName, "a changed language changes the key")
    check(CacheKey(voice: "v", rate: 0.5, language: "en-GB", appVersion: "0.2.0").folderName != key.folderName, "a changed app version changes the key")

    // Everything is under the root, and private.
    let walker = FileManager.default.enumerator(at: tmp.appendingPathComponent("caches"), includingPropertiesForKeys: nil)
    var outside = 0
    while let url = walker?.nextObject() as? URL {
        if !url.standardizedFileURL.path.hasPrefix(tmp.appendingPathComponent("caches").standardizedFileURL.path) { outside += 1 }
    }
    same(outside, 0, "no file outside the Caches folder")
    let mode = (try? FileManager.default.attributesOfItem(atPath: rebuilt.directory.path)[.posixPermissions] as? Int) ?? -1
    same(mode & 0o777, 0o700, "the cache folder is private")
}

do {
    // The size bound: each phrase is 9600 bytes; the limit holds about five.
    let root = tmp.appendingPathComponent("small/phrases", isDirectory: true)
    let key = CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")
    let cache = PhraseCache(root: root, key: key, synth: FakeSynth(), maxBytes: 50_000)
    buildCache(cache, texts: (0..<40).map { "Phrase \($0)." })
    let total = ((try? FileManager.default.contentsOfDirectory(at: cache.directory, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
        .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    check(total <= 50_000 && total > 0, "the cache stays inside its size limit, holds \(total) bytes")
}

do {
    // The write route fails: the say route is used. Both fail: spoken live.
    let root = tmp.appendingPathComponent("fallback/phrases", isDirectory: true)
    let key = CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")
    let primary = FakeSynth(); primary.fail = true
    let backup = FakeSynth()
    let cache = PhraseCache(root: root, key: key, synth: primary, fallback: backup)
    buildCache(cache, texts: ["Host live."])
    check(cache.usedFallback, "the say route is used when write fails")
    check(cache.samples(for: "Host live.") != nil, "and its speech is cached")
    // After two failures in a row the write route is not tried again.
    let root3 = tmp.appendingPathComponent("giveup/phrases", isDirectory: true)
    let dead = FakeSynth(); dead.fail = true
    let good = FakeSynth()
    let cache3 = PhraseCache(root: root3, key: key, synth: dead, fallback: good)
    buildCache(cache3, texts: (0..<6).map { "Phrase \($0)." })
    same(dead.calls.count, PhraseCache.giveUpAfter, "a write route that keeps failing is given up after \(PhraseCache.giveUpAfter) tries")
    same(good.calls.count, 6, "and every phrase still comes from the say route")
    let root2 = tmp.appendingPathComponent("nofallback/phrases", isDirectory: true)
    let broken = FakeSynth(); broken.fail = true
    let cache2 = PhraseCache(root: root2, key: key, synth: broken, fallback: broken)
    buildCache(cache2, texts: ["Host live."])
    check(cache2.samples(for: "Host live.") == nil && !cache2.isReady("Host live."), "a phrase that cannot be made is not cached, so it is spoken live")
    let sample: [Float] = [0, 0.5, -0.5, 1, -1]
    let back = PhraseCache.decode(PhraseCache.encode(sample))
    check(zip(sample, back).allSatisfy { abs($0 - $1) < 0.001 }, "the stored form reads back")
}

// MARK: the player (tone and speech start together; done only after sound)

final class FakeSource: PhraseSource {
    var cached: [String: [Float]] = [:]
    var liveText: [String] = []
    var liveCompletion: (([Float]?) -> Void)?
    func samples(for text: String) -> [Float]? { cached[text] }
    func speakLive(_ text: String, completion: @escaping ([Float]?) -> Void) { liveText.append(text); liveCompletion = completion }
}
func info(_ id: UInt64, _ text: String, tone: Int32 = Int32(AV_TONE_MUTED), notice: Bool = false) -> AnnouncementInfo {
    AnnouncementInfo(id: id, text: text, phraseKey: "", untestedNotice: notice, tone: tone)
}

do {
    let sink = NullSink(); sink.running = true
    let source = FakeSource()
    source.cached["Host muted."] = [0.1, 0.2]
    var done: [UInt64] = []
    let player = AnnouncementPlayer(sink: sink, phrases: source, done: { done.append($0) })

    player.handle(info(1, "Host muted."))
    check(sink.calls.contains("play:11"), "a cached phrase starts its tone and speech in one call (the same instant)")
    check(done.isEmpty, "not done while the sound is playing")
    sink.completions.removeFirst()()
    same(done, [1], "done is reported after the sound was heard")

    // Not cached: the tone plays now, live speech follows through the same sink.
    sink.calls = []
    player.handle(info(2, "Host gain 24 decibels.", tone: Int32(AV_TONE_GAIN_HOST)))
    same(sink.calls.filter { $0.hasPrefix("play") }, ["play:10"], "an uncached phrase plays its tone at once")
    sink.completions.removeFirst()()
    same(source.liveText, ["Host gain 24 decibels."], "then the speech is made live")
    check(done == [1], "still not done")
    source.liveCompletion?([0.3, 0.3])
    same(sink.calls.filter { $0.hasPrefix("play") }, ["play:10", "play:01"], "live speech plays through the same sink")
    sink.completions.removeFirst()()
    same(done, [1, 2], "done after the live speech")

    // An interruption: the first is cut and never reported done.
    sink.completions = []
    player.handle(info(3, "Host muted."))
    let cut = sink.completions.removeFirst()
    player.handle(info(4, "Host muted."))
    cut()
    check(!done.contains(3), "an interrupted announcement is not reported done")
    sink.completions.removeFirst()()
    check(done.contains(4), "the interrupting one is")

    // Flush (output lost) drops live speech that was still being made.
    sink.calls = []
    player.handle(info(5, "Guest gain 10 decibels.", tone: Int32(AV_TONE_GAIN_GUEST)))
    sink.completions.removeFirst()()
    player.flush()
    source.liveCompletion?([0.3])
    check(!sink.calls.contains("play:01"), "speech that finishes after a flush is not played")
    check(!done.contains(5), "and is not reported done")

    // The untested notice: spoken, then done exactly once. It has no tone.
    sink.calls = []; done = []
    source.cached["This notice."] = [0.2]
    player.handle(info(6, "This notice.", tone: 0, notice: true))
    same(sink.calls.filter { $0.hasPrefix("play") }, ["play:01"], "the notice is speech only")
    check(done.isEmpty, "the notice is not done before it is heard")
    sink.completions.removeFirst()()
    same(done, [6], "the notice is done once after it was heard")
    player.handle(info(7, "Host muted."))
    sink.completions.removeFirst()()
    same(done, [6, 7], "the queue moves on after the notice")

    // A mute interrupts the notice: the notice is not reported done.
    player.handle(info(8, "This notice.", tone: 0, notice: true))
    let cutNotice = sink.completions.removeFirst()
    player.handle(info(9, "Host muted."))
    cutNotice()
    check(!done.contains(8), "an interrupted notice is never marked done")

    // Nothing at all: done at once.
    player.handle(info(10, "", tone: 0))
    check(done.contains(10), "an announcement with no tone and no text is done at once")

    // No running sink: no call at all.
    let idle = NullSink()
    let quiet = AnnouncementPlayer(sink: idle, phrases: source, done: { _ in check(false, "done after silence") })
    quiet.handle(info(11, "Host muted."))
    check(idle.calls.isEmpty, "with no output running the sink is never called")
}

// MARK: the first choice of output is not announced, through the real core

do {
    let lock = NSLock()
    var texts: [String] = []
    let b = CoreBridge(store: nil, sink: nil, callbackQueue: callbacks)
    b.onAnnouncementOnCoreQueue = { a in lock.lock(); texts.append(a.text); lock.unlock(); b.announcementDone(a.id) }
    func seen() -> [String] { lock.lock(); defer { lock.unlock() }; return texts }
    do {
        try b.start(initialOutput: Int32(AV_OUTPUT_NONE_CHOSEN))
        b.requestStatusSpeech()
        Thread.sleep(forTimeInterval: 0.2)
        check(seen().isEmpty, "with no output chosen the core announces nothing")
        b.outputChanged(Int32(AV_OUTPUT_CHOSEN))
        Thread.sleep(forTimeInterval: 0.3)
        check(!seen().contains("Announcements resumed."), "choosing the first output does not say resumed")
        b.outputChanged(Int32(AV_OUTPUT_LOST))
        b.outputChanged(Int32(AV_OUTPUT_AVAILABLE))
        waitFor("resumed after a real return") { seen().contains("Announcements resumed.") }
    } catch { check(false, "the output bridge did not start: \(error)") }
    b.shutdown()
}

// MARK: latency: announcement callback to the sink, through the real core and a simulated sink

final class SimulatedSink: AudioSink {
    var isRunning: Bool { true }
    var onPlay: (() -> Void)?
    func start(deviceUID: String) throws {}
    func stop() {}
    func cancelPlayback() {}
    func play(tone: [Float], speech: [Float], completion: @escaping () -> Void) {
        onPlay?()
        completion()
    }
}
final class AnyPhrase: PhraseSource {
    let speech = [Float](repeating: 0.1, count: 48_000)
    func samples(for text: String) -> [Float]? { speech }
    func speakLive(_ text: String, completion: @escaping ([Float]?) -> Void) { completion(nil) }
}

do {
    let simulated = SimulatedSink()
    var bridgeRef: CoreBridge?
    let player = AnnouncementPlayer(sink: simulated, phrases: AnyPhrase(), done: { bridgeRef?.announcementDone($0) })
    let b = CoreBridge(store: nil, sink: nil, callbackQueue: callbacks)
    bridgeRef = b
    let lock = NSLock()
    var started: UInt64 = 0
    var samples: [Double] = []
    let each = DispatchSemaphore(value: 0)
    b.onAnnouncementOnCoreQueue = { a in lock.lock(); started = DispatchTime.now().uptimeNanoseconds; lock.unlock(); player.handle(a) }
    simulated.onPlay = {
        let end = DispatchTime.now().uptimeNanoseconds
        lock.lock(); samples.append(Double(end - started) / 1_000_000); lock.unlock()
        each.signal()
    }
    do {
        try b.start(initialOutput: Int32(AV_OUTPUT_AVAILABLE))
        let runs = 300
        for _ in 0..<runs {
            b.requestTestAnnouncement()
            if each.wait(timeout: .now() + 5) == .timedOut { failures += 1; print("FAIL: latency run timed out"); break }
        }
        lock.lock(); let sorted = samples.sorted(); lock.unlock()
        if sorted.count == runs {
            let p99 = sorted[Int(Double(runs) * 0.99)]
            print(String(format: "announcement callback to sink: median %.3f ms, p99 %.3f ms", sorted[runs / 2], p99))
            // 5 ms at the 99th percentile. Runner timings are noisy: loosen
            // only with Jacob's agreement (step 4 brief 4.1 item 9).
            check(p99 < 5, "callback to buffer scheduled p99 \(p99) ms is under 5 ms")
        } else { check(false, "latency: expected \(runs) samples, got \(sorted.count)") }
    } catch { check(false, "the latency bridge did not start: \(error)") }
    b.shutdown()
}


// MARK: pull request 9 fixes

do {
    // L1: a cache file that is too big is ignored, and a loud one is held at the tone peak.
    let root = tmp.appendingPathComponent("l1/phrases", isDirectory: true)
    let key = CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")
    let cache = PhraseCache(root: root, key: key, synth: FakeSynth())
    try? cache.prepare()
    try? Data(count: PhraseCache.maxFileBytes + 2).write(to: cache.file(for: "Big."))
    check(cache.samples(for: "Big.") == nil, "a cache file over the size limit is ignored")
    try? PhraseCache.encode([1, -1, 1, -1]).write(to: cache.file(for: "Loud."))
    let loud = cache.samples(for: "Loud.") ?? []
    check(!loud.isEmpty && loud.allSatisfy { abs($0) <= ToneBank.peakCap + 1e-6 }, "a full scale cache file is held at the tone peak")
}

func script(_ name: String, _ body: String) -> String {
    let url = tmp.appendingPathComponent(name)
    try? "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url.path
}

func renderSay(_ exe: String, timeout: TimeInterval, text: String = "Hello.") -> (Bool, TimeInterval) {
    let say = SayFileSynthesiser(scratch: tmp.appendingPathComponent("scratch", isDirectory: true), executable: exe, timeout: timeout)
    let done = DispatchSemaphore(value: 0)
    var failed = false
    let start = Date()
    say.render(text, key: CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")) { r in
        if case .failure = r { failed = true }
        done.signal()
    }
    if done.wait(timeout: .now() + 20) == .timedOut { return (false, 20) }
    return (failed, Date().timeIntervalSince(start))
}

do {
    // L2: a say that hangs is stopped; a say that exits at once does not raise on the write.
    let hung = renderSay(script("hang.sh", "exec sleep 30"), timeout: 0.5)
    check(hung.0 && hung.1 < 10, "a say that hangs is stopped after the timeout, took \(hung.1) s")
    let big = String(repeating: "x", count: 2_000_000)
    let quick = renderSay(script("quick.sh", "exit 0"), timeout: 5, text: big)
    check(quick.0, "a write to a pipe that say already closed fails quietly, with no crash")
}

do {
    // Carol 3: live speech falls back to the say route when the write route gives nothing.
    let key = CacheKey(voice: "", rate: 0.5, language: "en", appVersion: "1")
    let cache = PhraseCache(root: tmp.appendingPathComponent("live/phrases", isDirectory: true), key: key, synth: FakeSynth())
    let dead = FakeSynth(); dead.fail = true
    let good = FakeSynth()
    func live(_ service: SpeechService) -> [Float]? {
        let done = DispatchSemaphore(value: 0)
        var out: [Float]?
        service.speakLive("Test.") { out = $0; done.signal() }
        _ = done.wait(timeout: .now() + 5)
        return out
    }
    check(live(SpeechService(cache: cache, live: dead, liveFallback: good)) != nil, "live speech falls back to the say route")
    same(good.calls, ["Test."], "the fallback was asked once")
    check(live(SpeechService(cache: cache, live: dead)) == nil, "with no fallback a failed live render gives nothing")
    let fine = FakeSynth(), unused = FakeSynth()
    check(live(SpeechService(cache: cache, live: fine, liveFallback: unused)) != nil && unused.calls.isEmpty, "the fallback is not used when the write route works")
}

do {
    // Carol 1: the Vocaster entry carries the warning.
    let v = OutputDevice(uid: "u", name: "Vocaster Two USB", isBluetooth: false, isVocaster: true)
    same(StatusText.outputItemTitle(v), "Vocaster Two USB, warning: speech may be heard on calls or recordings", "the Vocaster entry has the warning suffix")
    let plain = OutputDevice(uid: "p", name: "Speakers", isBluetooth: false, isVocaster: false)
    same(StatusText.outputItemTitle(plain), "Speakers", "an ordinary output has no suffix")
    let bt = OutputDevice(uid: "b", name: "Buds", isBluetooth: true, isVocaster: false)
    same(StatusText.outputItemTitle(bt), "Buds, Bluetooth: delay cannot be removed", "a Bluetooth output keeps its note")
}

do {
    // Carol 2: the queue is released at once after an engine restart and after failed live speech.
    let sink = NullSink(); sink.running = true
    let source = FakeSource()
    source.cached["Host muted."] = [0.1]
    var done: [UInt64] = []
    let player = AnnouncementPlayer(sink: sink, phrases: source, done: { done.append($0) })
    player.handle(info(1, "Host muted."))
    player.flush()
    sink.completions.removeFirst()()
    check(done.isEmpty, "a cut announcement is not reported done by the old completion")
    player.replayCut()
    sink.completions.removeFirst()()
    same(done, [1], "after a restart the cut announcement plays again and is reported done")
    player.replayCut()
    same(sink.completions.count, 0, "nothing more is replayed")
    player.flush(); player.replayCut()
    same(sink.completions.count, 0, "a flush with nothing playing replays nothing")

    // The output manager tells the player only after a successful restart.
    let s2 = NullSink(), d2 = FakeDirectory()
    var restarts = 0
    let m = OutputManager(sink: s2, directory: d2, report: { _ in }, flush: {}, restarted: { restarts += 1 })
    d2.present = ["a"]
    m.choose("a")
    m.configurationChanged()
    same(restarts, 1, "a configuration restart is announced to the player once")
    d2.present = []
    m.configurationChanged()
    same(restarts, 1, "a failed restart is not")

    // Failed live speech frees the queue; a failed notice does not.
    var done2: [UInt64] = []
    let p2 = AnnouncementPlayer(sink: sink, phrases: source, done: { done2.append($0) })
    p2.handle(info(2, "Uncached text.", tone: 0))
    source.liveCompletion?(nil)
    same(done2, [2], "live speech that could not be made releases the queue")
    p2.handle(info(3, "Uncached notice.", tone: 0, notice: true))
    source.liveCompletion?(nil)
    same(done2, [2], "an untested notice that could not be spoken is not marked done")
}

do {
    // stopSound: cuts the sound, releases the queue once, and the next announcement plays.
    let sink = NullSink(); sink.running = true
    let source = FakeSource()
    source.cached["Host muted."] = [0.1]
    var done: [UInt64] = []
    let player = AnnouncementPlayer(sink: sink, phrases: source, done: { done.append($0) })
    player.handle(info(1, "Host muted."))
    sink.calls = []
    player.stopSound()
    check(sink.calls.contains("cancel"), "stopSound cuts the sound that was playing")
    same(done, [1], "stopSound reports the stopped announcement done exactly once")
    sink.completions.removeFirst()()
    same(done, [1], "the old completion arriving later does not report done again")
    player.stopSound()
    same(done, [1], "stopSound with nothing playing reports nothing")
    sink.calls = []
    player.handle(info(2, "Host muted."))
    check(sink.calls.contains("play:11"), "the next announcement plays after a stop")
    sink.completions.removeFirst()()
    same(done, [1, 2], "and is reported done once heard")
}

do {
    // The latency probe keeps numbers only.
    let probe = LatencyProbe()
    check(probe.summary() == nil, "no measurements, no summary")
    probe.scheduled()
    check(probe.summary() == nil, "a hand-off with no begin is not counted")
    probe.begin(); probe.scheduled(); probe.scheduled()
    check(probe.summary()?.hasPrefix("latency probe: n=1 ") == true, "one begin gives one measurement")
}

runStep4cTests()

if failures == 0 { print("All Swift tests passed.") }
exit(failures == 0 ? 0 : 1)
