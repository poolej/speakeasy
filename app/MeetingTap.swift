// Meeting mode: hears what meeting apps play (Zoom, Teams, a browser) straight from macOS,
// without the microphone, and streams it to the speech server as "them". Nothing is kept:
// the sound goes to the server in small pieces, which turns it into text and discards it.
// Needs macOS 14.2 or later, and the person's OK to "record system audio" (asked once).
import Foundation
import CoreAudio
import AudioToolbox
import AppKit

@available(macOS 14.2, *)
final class MeetingTap {
    /// meeting apps, by the start of their bundle id (helpers such as Chrome's are included)
    static let apps: [(String, String)] = [
        ("us.zoom", "Zoom"), ("com.microsoft.teams", "Teams"), ("com.cisco.webex", "Webex"),
        ("com.tinyspeck.slackmacgap", "Slack"), ("com.hnc.Discord", "Discord"), ("com.apple.FaceTime", "FaceTime"),
        // FaceTime's app doesn't play the call: the system's call service (avconferenced) does
        ("com.apple.avconferenced", "FaceTime"),
        ("com.google.Chrome", "Chrome"), ("com.apple.Safari", "Safari"),
        ("org.mozilla.firefox", "Firefox"), ("com.microsoft.edgemac", "Edge"), ("company.thebrowser", "Arc"),
        ("com.brave.Browser", "Brave")]
    let send: URL
    var testMatch = ProcessInfo.processInfo.environment["SPEAKEASY_TAP_MATCH"]   // tests: a program's name

    private var tapID = AudioObjectID(kAudioObjectUnknown), aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapped: [AudioObjectID] = []
    // Setting up the tap takes macOS a few seconds, so it all happens on this queue, never on
    // the main thread (that froze the window). The page reads hearing/ready through the lock.
    private let work = DispatchQueue(label: "meeting-setup")
    private var _hearing: [String] = [], _ready = false
    var hearing: [String] { lock.lock(); defer { lock.unlock() }; return _hearing }
    var ready: Bool { lock.lock(); defer { lock.unlock() }; return _ready }
    private func set(hearing h: [String]? = nil, ready r: Bool? = nil) {
        lock.lock(); if let h = h { _hearing = h }; if let r = r { _ready = r }; lock.unlock()
    }
    private var tapDesc: CATapDescription?
    private var rate = 48000.0, channels = 1, interleaved = true
    private var scan: Timer?
    private let lock = NSLock()
    private var pending: [Float] = [], carry: [Float] = []
    private var running = false, sender: Thread?
    private(set) var level: Float = 0

    init(server: URL) { send = server.appendingPathComponent("chunk/them") }

    func start() {
        running = true
        work.async { self.rescan() }
        scan = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.work.async { if self.running { self.rescan() } }
        }
        let t = Thread { [weak self] in self?.sendLoop() }; sender = t; t.start()
    }

    /// stop listening, then wait until everything heard so far has reached the server
    func stop(_ done: @escaping () -> Void) {
        scan?.invalidate(); scan = nil
        work.async { [self] in
            teardown()
            lock.lock(); running = false; lock.unlock()
            while sender?.isFinished == false { Thread.sleep(forTimeInterval: 0.02) }
            DispatchQueue.main.async(execute: done)
        }
    }

    // MARK: which processes to hear
    private func rescan() {
        var want: [AudioObjectID] = [], names: [String] = []
        for p in Self.processes() {
            let bundle = Self.string(p, kAudioProcessPropertyBundleID) ?? ""
            var name: String?
            if let t = testMatch, !t.isEmpty {
                var pid = pid_t(0); var size = UInt32(MemoryLayout<pid_t>.size)
                var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                if AudioObjectGetPropertyData(p, &addr, 0, nil, &size, &pid) == noErr,
                   NSRunningApplication(processIdentifier: pid) == nil, Self.programName(pid) == t { name = t }
            } else {
                let pid = Self.pid(p)
                if pid == getpid() { continue }            // never Speakeasy's own sound
                if bundle.hasPrefix("com.apple.WebKit") {
                    // web pages play sound from a WebKit process that any app's web view can
                    // own (Speakeasy's window, Mail, FaceTime...): count it only for Safari
                    name = Self.owner(pid).hasPrefix("com.apple.Safari") ? "Safari" : nil
                } else {
                    name = Self.apps.first { bundle.hasPrefix($0.0) }?.1
                }
            }
            if let n = name { want.append(p); if !names.contains(n) { names.append(n) } }
        }
        set(hearing: names)
        if want.isEmpty || want.sorted() == tapped.sorted() { return }
        // a meeting app gained a process (browsers do): change what the running tap hears.
        // Rebuilding it instead would leave a gap of a few seconds with nothing heard.
        if let d = tapDesc, tapID != kAudioObjectUnknown {
            d.processes = want
            var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyDescription, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var obj: AnyObject = d
            let err = withUnsafePointer(to: &obj) { AudioObjectSetPropertyData(tapID, &addr, 0, nil, UInt32(MemoryLayout<AnyObject>.size), $0) }
            if err == noErr { tapped = want; return }
        }
        teardown()
        build(want)
    }

    static func pid(_ p: AudioObjectID) -> pid_t {
        var pid = pid_t(0); var size = UInt32(MemoryLayout<pid_t>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(p, &addr, 0, nil, &size, &pid) == noErr ? pid : -1
    }

    /// The app a helper process works for: a WebKit process "belongs" to the app whose web view
    /// started it. macOS keeps that link; this asks for it (by name, as it isn't public).
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
        "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }
    static func owner(_ pid: pid_t) -> String {
        guard pid > 0, let r = responsible?(pid), r > 0 else { return "" }
        return NSRunningApplication(processIdentifier: r)?.bundleIdentifier ?? ""
    }

    static func processes() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func string(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func programName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? (String(cString: buf) as NSString).lastPathComponent : ""
    }

    // MARK: the tap
    private func build(_ procs: [AudioObjectID]) {
        let desc = CATapDescription(stereoMixdownOfProcesses: procs)
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted        // the person still hears the meeting as usual
        desc.isPrivate = true
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else { return }
        tapID = tap; tapDesc = desc
        var fmt = AudioStreamBasicDescription(); var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &fmt) == noErr {
            rate = fmt.mSampleRate; channels = max(1, Int(fmt.mChannelsPerFrame))
            interleaved = fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        }
        var outDev = AudioObjectID(kAudioObjectUnknown); size = UInt32(MemoryLayout<AudioObjectID>.size)
        addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &outDev)
        let outUID = Self.string(outDev, kAudioDevicePropertyDeviceUID) ?? ""
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Speakeasy meeting", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]]]
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { teardown(); return }
        let err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, DispatchQueue(label: "meeting-audio")) { [weak self] _, input, _, _, _ in
            self?.take(input)
        }
        guard err == noErr, AudioDeviceStart(aggID, procID) == noErr else { teardown(); return }
        tapped = procs; set(ready: true)
    }

    private func teardown() {
        if aggID != kAudioObjectUnknown {
            if let p = procID { AudioDeviceStop(aggID, p); AudioDeviceDestroyIOProcID(aggID, p) }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil; aggID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown); tapped = []
        tapDesc = nil; set(ready: false)
    }

    // MARK: sound to 16 kHz mono, then to the server
    private func take(_ input: UnsafePointer<AudioBufferList>) {
        let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var mono: [Float] = []
        if interleaved, let b = bufs.first, let d = b.mData {
            let ch = max(1, Int(b.mNumberChannels)), n = Int(b.mDataByteSize) / 4 / ch
            let p = d.assumingMemoryBound(to: Float.self)
            mono = (0..<n).map { i in var s: Float = 0; for c in 0..<ch { s += p[i * ch + c] }; return s / Float(ch) }
        } else if !bufs.isEmpty {
            let n = Int(bufs[0].mDataByteSize) / 4
            mono = [Float](repeating: 0, count: n)
            for b in bufs { if let d = b.mData { let p = d.assumingMemoryBound(to: Float.self); for i in 0..<n { mono[i] += p[i] / Float(bufs.count) } } }
        }
        lock.lock(); defer { lock.unlock() }
        let buf = carry + mono, ratio = rate / 16000
        let n = Int(Double(buf.count) / ratio)
        var out = [Float](repeating: 0, count: n), sq: Float = 0
        for i in 0..<n {
            let a = Int(Double(i) * ratio), b = max(a + 1, Int(Double(i + 1) * ratio))
            var s: Float = 0; for j in a..<min(b, buf.count) { s += buf[j] }; out[i] = s / Float(b - a); sq += out[i] * out[i]
        }
        carry = Array(buf[min(buf.count, Int(Double(n) * ratio))...])
        pending += out
        level = n > 0 ? (sq / Float(n)).squareRoot() : 0
    }

    private func sendLoop() {
        while true {
            Thread.sleep(forTimeInterval: 0.25)
            lock.lock(); let chunk = pending; pending = []; let more = running; lock.unlock()
            if !chunk.isEmpty { post(chunk) }
            if !more { break }
        }
    }

    private func post(_ samples: [Float]) {
        var req = URLRequest(url: send, timeoutInterval: 30); req.httpMethod = "POST"
        req.httpBody = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        done.wait()
    }
}
