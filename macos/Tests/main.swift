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
    try bridge.start()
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

if failures == 0 { print("All Swift tests passed.") }
exit(failures == 0 ? 0 : 1)
