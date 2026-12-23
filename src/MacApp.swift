import AppKit
import CoreAudio
import Foundation

struct Device {
    let name: String
    let uid: String
}
func devices() -> [Device] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
    func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: CFString? = nil
        var s = UInt32(MemoryLayout<CFString?>.size)
        let rc = withUnsafeMutablePointer(to: &result) { ptr in AudioObjectGetPropertyData(id, &a, 0, nil, &s, ptr) }
        guard rc == noErr, let result = result else { return nil }
        return result as String
    }
    return ids.compactMap { id in
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var s: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr, s > 0,
              let name = string(id, kAudioObjectPropertyName), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        return Device(name: name, uid: uid)
    }.sorted {$0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending}
}

struct State: Decodable {
    let connected: Bool
    let mute: [Int]?
    let gain: [Int]?
    let enhance: [Int]?
    let phantom: [Int]?
    var frontPanel: Int? = nil
    var bluetoothPower: Int? = nil
    var bluetoothVolume: Int? = nil
}
struct Event: Decodable {
    let text: String
    let cue: String?
    let priority: Int
}
struct Message: Decodable {
    let state: State?
    let event: Event?
}
final class FeedbackApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let defaults = UserDefaults.standard
    var backend: Process?
    var buffer = Data()
    var state = State(connected: false, mute: nil, gain: nil, enhance: nil, phantom: nil)
    var speechEnabled: Bool { defaults.object(forKey: "speechEnabled") as? Bool ?? true }
    var tonesEnabled: Bool { defaults.object(forKey: "tonesEnabled") as? Bool ?? true }
    var reminderEnabled: Bool { defaults.object(forKey: "reminderEnabled") as? Bool ?? true }
    var outputUID: String? { defaults.string(forKey: "outputUID") }
    var volume: Float { defaults.object(forKey: "volume") as? Float ?? 0.5 }
    var playing: NSSound?
    var playbackEnd: Timer?
    var generation = 0
    var lastPriority = 0
    var queuedEvent: Event?
    var synthesizing = false
    var temporarySpeech: URL?
    var lastText = ""
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setIcon("mic.badge.ellipsis", label: "Vocaster Feedback, connecting")
        statusItem.button?.setAccessibilityLabel("Vocaster Feedback, connecting")
        statusItem.menu = menu
        menu.delegate = self
        startReader()
        rebuildMenu()
    }
    func startReader() {
        guard backend == nil else { return }
        let resources = Bundle.main.resourceURL!
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3") // shortcut: system Python until the Rust reader replaces it
        p.arguments = ["-u", resources.appendingPathComponent("backend.py").path, resources.appendingPathComponent("vocaster-usb").path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(data) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.backend = nil
                self?.state = State(connected: false, mute: nil, gain: nil, enhance: nil, phantom: nil)
                self?.updateTitle()
            }
        }
        do { try p.run(); backend = p }
        catch { setIcon("mic.slash", label: "Vocaster Feedback, reader unavailable") }
    }
    func consume(_ data: Data) {
        buffer.append(data)
        while let index = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: index)
            buffer.removeSubrange(...index)
            guard let message = try? JSONDecoder().decode(Message.self, from: Data(line)) else { continue }
            if let next = message.state {
                state = next
                if !state.connected { stopPlayback() }
                updateTitle()
            }
            if let event = message.event {
                lastText = event.text
                announce(event)
            }
        }
    }
    func statusText() -> String {
        guard state.connected, let m = state.mute, let g = state.gain, m.count == 2, g.count == 2 else { return "Vocaster not connected. Microphone state unknown." }
        let bluetooth = state.bluetoothPower == 1 ? "Bluetooth power on" : (state.bluetoothPower == 0 ? "Bluetooth power off" : "Bluetooth power unknown")
        let selection = state.frontPanel == 0 ? "Host gain selected." : (state.frontPanel == 1 ? "Guest gain selected." : "")
        return "Host microphone \(m[0] == 1 ? "muted" : "unmuted"), gain \(g[0]) decibels. Guest microphone \(m[1] == 1 ? "muted" : "unmuted"), gain \(g[1]) decibels. \(selection) \(bluetooth)."
    }
    func setIcon(_ symbol: String, label: String) {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            ?? NSImage(systemSymbolName: "mic", accessibilityDescription: label)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.title = ""
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
    }
    func updateTitle() {
        let symbol = !state.connected ? "mic.badge.ellipsis" : ((state.mute?.first == 1) ? "mic.slash.fill" : "mic.fill")
        setIcon(symbol, label: "Vocaster Feedback. " + statusText())
    }
    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }
    func item(_ text: String, _ action: Selector? = nil, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: text, action: action, keyEquivalent: key)
        i.target = self
        return i
    }
    func rebuildMenu() {
        menu.removeAllItems()
        menu.addItem(item(statusText()))
        if !lastText.isEmpty { menu.addItem(item("Last event: " + lastText)) }
        menu.addItem(item("Speak current status", #selector(speakStatus)))
        if backend == nil { menu.addItem(item("Reconnect reader", #selector(reconnect))) }
        menu.addItem(.separator())
        let s = item("Spoken announcements", #selector(toggleSpeech)); s.state = speechEnabled ? .on : .off; menu.addItem(s)
        let t = item("Mute and unmute tones", #selector(toggleTones)); t.state = tonesEnabled ? .on : .off; menu.addItem(t)
        let r = item("Muted reminder every 15 seconds", #selector(toggleReminder)); r.state = reminderEnabled ? .on : .off; menu.addItem(r)
        let outputMenu = NSMenu(title: "Announcement output")
        let off = item("No output selected (silent)", #selector(selectOutput(_:))); off.state = outputUID == nil ? .on : .off; outputMenu.addItem(off)
        for d in devices() {
            let label = d.name.lowercased().contains("vocaster") ? d.name + " (may enter call mix)" : d.name
            let choice = item(label, #selector(selectOutput(_:)))
            choice.representedObject = d.uid
            choice.state = outputUID == d.uid ? .on : .off
            outputMenu.addItem(choice)
        }
        let output = item("Announcement output"); output.submenu = outputMenu; menu.addItem(output)
        let levels = NSMenu(title: "Announcement volume")
        for pct in [25,50,75,100] {
            let v = item("\(pct) percent", #selector(selectVolume(_:)))
            v.representedObject = pct
            v.state = abs(volume - Float(pct)/100) < 0.01 ? .on : .off
            levels.addItem(v)
        }
        let v = item("Announcement volume"); v.submenu = levels; menu.addItem(v)
        menu.addItem(item("Test announcement", #selector(testAudio)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Vocaster Feedback", #selector(quit), key: "q"))
    }
    @objc func selectOutput(_ sender: NSMenuItem) {
        stopPlayback()
        if let uid = sender.representedObject as? String {
            defaults.set(uid,forKey:"outputUID")
            announce(Event(text:"Vocaster feedback output selected",cue:nil,priority:3), force:true)
        } else { defaults.removeObject(forKey:"outputUID") }
    }
    @objc func selectVolume(_ sender: NSMenuItem) { if let pct = sender.representedObject as? Int {defaults.set(Float(pct)/100,forKey:"volume")} }
    @objc func toggleSpeech(){defaults.set(!speechEnabled,forKey:"speechEnabled"); stopPlayback()}
    @objc func toggleTones(){defaults.set(!tonesEnabled,forKey:"tonesEnabled")}
    @objc func toggleReminder(){defaults.set(!reminderEnabled,forKey:"reminderEnabled")}
    @objc func speakStatus(){announce(Event(text:statusText(),cue:nil,priority:3),force:true)}
    @objc func testAudio(){announce(Event(text:"Vocaster feedback test",cue:"mute",priority:3),force:true)}
    @objc func reconnect(){startReader()}
    @objc func quit(){NSApp.terminate(nil)}
    func stopPlayback(clearQueue: Bool = true){
        generation += 1
        playing?.stop(); playing=nil
        playbackEnd?.invalidate(); playbackEnd=nil
        if clearQueue { queuedEvent=nil }
        if let path=temporarySpeech { try? FileManager.default.removeItem(at:path); temporarySpeech=nil }
        synthesizing=false
    }
    func announce(_ e: Event, force: Bool = false) {
        // Never fall back to the default call mix if the selected device is absent.
        guard let uid=outputUID, devices().contains(where:{$0.uid == uid}) else {return}
        if e.cue=="reminder" && (!reminderEnabled || !tonesEnabled || !state.connected || state.mute?.first != 1){return}
        if !speechEnabled && (e.cue == nil || !tonesEnabled) && !force {return}
        if e.priority < lastPriority && (synthesizing || playing != nil) {
            // Never discard an entire gain adjustment just because mute speech is playing.
            if e.priority > 0 { queuedEvent=e }
            return
        }
        if e.cue=="reminder" && (synthesizing || playing != nil) {return}
        if let pending=queuedEvent,
           pending.text.split(separator:" ").prefix(2).elementsEqual(e.text.split(separator:" ").prefix(2)) {
            queuedEvent=nil
        }
        stopPlayback(clearQueue: force || !state.connected)
        lastPriority=e.priority
        let token=generation
        var paths:[URL]=[]
        let res=Bundle.main.resourceURL!
        if let cue=e.cue,(tonesEnabled || force){paths.append(res.appendingPathComponent(cue + ".wav"))}
        // Repeated reminder is a tone only. Speech on transitions is independently configurable.
        if e.cue=="reminder" || (!speechEnabled && !force) {
            play(paths,uid:uid,token:token);return
        }
        let fileName=Data(e.text.utf8).base64EncodedString().replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"+",with:"-") + ".aiff"
        let cached=res.appendingPathComponent("speech").appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath:cached.path) {
            paths.append(cached)
            play(paths,uid:uid,token:token)
            return
        }
        synthesizing=true
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let url=FileManager.default.temporaryDirectory.appendingPathComponent("vf-\(UUID().uuidString).aiff")
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/say")
            p.arguments=["-r","220","-o",url.path,e.text]
            p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
            var ok=false
            do { try p.run();p.waitUntilExit();ok=p.terminationReason == .exit && p.terminationStatus==0 && FileManager.default.fileExists(atPath:url.path) }catch{}
            DispatchQueue.main.async {
                guard let self=self,self.generation==token else {try? FileManager.default.removeItem(at:url);return}
                self.synthesizing=false
                if ok {paths.append(url); self.temporarySpeech=url} else {try? FileManager.default.removeItem(at:url)}
                self.play(paths,uid:uid,token:token)
            }
        }
    }
    func play(_ paths:[URL],uid:String,token:Int) {
        guard generation==token,outputUID==uid,devices().contains(where:{$0.uid==uid}) else {
            for url in paths where url.lastPathComponent.hasPrefix("vf-"){try? FileManager.default.removeItem(at:url)}
            return
        }
        guard let path=paths.first else {
            playing=nil
            lastPriority=0
            if let next=queuedEvent { queuedEvent=nil; announce(next) }
            return
        }
        let remaining=Array(paths.dropFirst())
        guard let sound=NSSound(contentsOf:path,byReference:false) else {
            play(remaining,uid:uid,token:token);return
        }
        if path.lastPathComponent.hasPrefix("vf-"){try? FileManager.default.removeItem(at:path)}
        sound.playbackDeviceIdentifier=uid
        sound.volume=volume
        playing=sound
        guard sound.play() else {playing=nil;play(remaining,uid:uid,token:token);return}
        playbackEnd=Timer.scheduledTimer(withTimeInterval:sound.duration+0.02,repeats:false){[weak self] _ in
            guard let self=self,self.generation==token else {return}
            self.playing=nil
            self.play(remaining,uid:uid,token:token)
        }
    }
    func applicationWillTerminate(_ notification:Notification){stopPlayback();backend?.terminate()}
}
let app=NSApplication.shared
let delegate=FeedbackApp()
app.delegate=delegate
app.run()
