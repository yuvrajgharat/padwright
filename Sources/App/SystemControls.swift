import AppKit
import CoreAudio
import IOKit

/// Volume and microphone level through CoreAudio.
enum Audio {
    private static let level: AudioObjectPropertySelector = 0x766D_7663      // 'vmvc', the level the volume keys use

    private static func device(_ input: Bool) -> AudioObjectID? {
        var a = AudioObjectPropertyAddress(mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let r = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return r == 0 && id != 0 ? id : nil
    }
    private static func address(_ s: AudioObjectPropertySelector, _ input: Bool) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }
    static func get(input: Bool) -> Double? {
        guard let d = device(input) else { return nil }
        for s in [level, kAudioDevicePropertyVolumeScalar] {
            var a = address(s, input), v = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectHasProperty(d, &a), AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == 0 { return Double(v) }
        }
        return !input && onMonitor(d) ? MonitorLink.shared.level(.volume) : nil
    }
    static func set(_ value: Double, input: Bool) {
        guard let d = device(input) else { return }
        for s in [level, kAudioDevicePropertyVolumeScalar] {
            var a = address(s, input), v = Float32(value)
            if AudioObjectHasProperty(d, &a), AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == 0 { break }
        }
        if !input, onMonitor(d) { _ = MonitorLink.shared.set(value, .volume); if value > 0 { beforeMute = nil }; return }
        if value > 0, muted(input: input) == true { setMuted(false, input: input) }
    }
    /// Sound through a monitor's cable has no level in macOS, so the monitor itself is asked.
    private static func onMonitor(_ d: AudioObjectID) -> Bool {
        var a = address(level, false)
        if AudioObjectHasProperty(d, &a) { return false }
        a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == 0 && (v == kAudioDeviceTransportTypeDisplayPort || v == kAudioDeviceTransportTypeHDMI)
    }
    nonisolated(unsafe) private static var beforeMute: Double?

    /// Wired or Bluetooth headphones, as opposed to speakers or a monitor.
    static func onHeadphones() -> Bool {
        guard let d = device(false) else { return false }
        func read(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var v = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectHasProperty(d, &a) && AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == 0 ? v : 0
        }
        let t = read(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
        return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
            || read(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) == 0x6864_706E     // 'hdpn'
    }
    static func muted(input: Bool) -> Bool? {
        guard let d = device(input) else { return nil }
        if !input, onMonitor(d) { return MonitorLink.shared.level(.volume).map { $0 == 0 } }
        var a = address(kAudioDevicePropertyMute, input), v = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(d, &a), AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == 0 else { return nil }
        return v != 0
    }
    static func setMuted(_ on: Bool, input: Bool) {
        guard let d = device(input) else { return }
        if !input, onMonitor(d) {
            if on { beforeMute = MonitorLink.shared.level(.volume); _ = MonitorLink.shared.set(0, .volume) }
            else { _ = MonitorLink.shared.set(beforeMute ?? 0.3, .volume); beforeMute = nil }
            return
        }
        var a = address(kAudioDevicePropertyMute, input), v = UInt32(on ? 1 : 0)
        _ = AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
    }
}

/// Built-in and Apple displays use their real backlight (private DisplayServices).
/// Other monitors are dimmed in software, which cannot go brighter than the monitor's own setting.
@MainActor
enum Brightness {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static var dim: [CGDirectDisplayID: Double] = [:]
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32

    static func displayUnderPointer() -> CGDirectDisplayID {
        guard let p = CGEvent(source: nil)?.location else { return CGMainDisplayID() }
        var id = CGDirectDisplayID(0), n = UInt32(0)
        return CGGetDisplaysWithPoint(p, 1, &id, &n) == .success && n > 0 ? id : CGMainDisplayID()
    }
    private static func hardware(_ id: CGDirectDisplayID) -> Double? {
        guard let lib, let s = dlsym(lib, "DisplayServicesGetBrightness") else { return nil }
        var v = Float(0)
        return unsafeBitCast(s, to: Get.self)(id, &v) == 0 ? Double(v) : nil
    }
    static var useDDC = false
    static func get(_ id: CGDirectDisplayID) -> Double {
        if let h = hardware(id) { return h }
        if useDDC, CGDisplayIsBuiltin(id) == 0, let v = MonitorLink.shared.level(.brightness) { return v }
        return dim[id] ?? 1
    }
    static func set(_ v: Double, _ id: CGDirectDisplayID) {
        if hardware(id) != nil, let lib, let s = dlsym(lib, "DisplayServicesSetBrightness") {
            _ = unsafeBitCast(s, to: Set.self)(id, Float(v))
        } else if useDDC, CGDisplayIsBuiltin(id) == 0, MonitorLink.shared.set(v, .brightness) {
            return
        } else {
            let k = Float(max(v, 0.15))           // never fully black
            dim[id] = Double(k)
            CGSetDisplayTransferByFormula(id, 0, k, 1, 0, k, 1, 0, k, 1)
        }
    }
}

/// Sets a monitor's own backlight and volume over the display cable (DDC/CI). Apple silicon only, and only when exactly one
/// external monitor is connected, because macOS gives no dependable way to tell two apart here.
final class MonitorLink: @unchecked Sendable {
    static let shared = MonitorLink()
    private typealias Make = @convention(c) (UnsafeRawPointer?, io_service_t) -> UnsafeMutableRawPointer?
    private typealias Transfer = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32
    private let lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    private let queue = DispatchQueue(label: "monitor")
    private let lock = NSLock()
    private var waiting: [MonitorControl: UInt16] = [:]
    private var top: [MonitorControl: Int] = [:]          // filled once the monitor has answered

    private func service() -> UnsafeMutableRawPointer? {
        guard let lib, let make = dlsym(lib, "IOAVServiceCreateWithService") else { return nil }
        var it = io_iterator_t(0), found: [io_service_t] = []
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &it) == 0 else { return nil }
        defer { IOObjectRelease(it); found.forEach { IOObjectRelease($0) } }
        while case let s = IOIteratorNext(it), s != 0 {
            let place = IORegistryEntryCreateCFProperty(s, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if place == "External" { found.append(s) } else { IOObjectRelease(s) }
        }
        return found.count == 1 ? unsafeBitCast(make, to: Make.self)(nil, found[0]) : nil
    }
    private func release(_ s: UnsafeMutableRawPointer) { Unmanaged<AnyObject>.fromOpaque(s).release() }

    func level(_ c: MonitorControl) -> Double? {
        guard let lib, let w = dlsym(lib, "IOAVServiceWriteI2C"), let r = dlsym(lib, "IOAVServiceReadI2C"), let s = service() else { return nil }
        defer { release(s) }
        for _ in 0..<3 {
            var ask = ddcAsk(c), answer = [UInt8](repeating: 0, count: 11)
            guard unsafeBitCast(w, to: Transfer.self)(s, 0x37, 0x51, &ask, UInt32(ask.count)) == 0 else { return nil }
            usleep(50_000)
            if unsafeBitCast(r, to: Transfer.self)(s, 0x37, 0, &answer, 11) == 0, let v = ddcParse(answer, c) {
                lock.lock(); top[c] = v.max; lock.unlock()
                return Double(v.now) / Double(v.max)
            }
        }
        return nil
    }
    /// Monitors are slow, so only the newest value is ever sent.
    func set(_ v: Double, _ c: MonitorControl) -> Bool {
        guard let lib, let sym = dlsym(lib, "IOAVServiceWriteI2C") else { return false }
        let write = unsafeBitCast(sym, to: Transfer.self)
        lock.lock()
        guard let most = top[c] else { lock.unlock(); return false }
        let idle = waiting[c] == nil
        waiting[c] = UInt16((v * Double(most)).rounded())
        lock.unlock()
        if idle {
            queue.async { [self] in
                usleep(30_000)
                lock.lock(); let v = waiting.removeValue(forKey: c); lock.unlock()
                guard let v, let s = service() else { return }
                // Some monitors ignore their own maximum, so go to one below it first.
                for level in Int(v) == most && v > 0 ? [v - 1, v] : [v] {
                    var d = ddcSet(c, level)
                    for _ in 0..<2 { _ = write(s, 0x37, 0x51, &d, UInt32(d.count)); usleep(20_000) }     // monitors lose messages
                    usleep(30_000)
                }
                release(s)
            }
        }
        return true
    }
}

/// Keyboard backlight through the private CoreBrightness framework.
@MainActor
enum KeyLight {
    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let c = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return c.init()
    }()
    private static let keyboard: UInt64 = {
        let s = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let client, client.responds(to: s), let ids = client.perform(s)?.takeRetainedValue() as? [NSNumber] else { return 1 }
        return ids.first?.uint64Value ?? 1
    }()
    private typealias Get = @convention(c) (UnsafeMutableRawPointer, OpaquePointer, UInt64) -> Float
    private typealias Set = @convention(c) (UnsafeMutableRawPointer, OpaquePointer, Float, UInt64) -> Bool

    static func get() -> Double? {
        let s = NSSelectorFromString("brightnessForKeyboard:")
        guard let client, client.responds(to: s), let m = client.method(for: s) else { return nil }
        return Double(unsafeBitCast(m, to: Get.self)(Unmanaged.passUnretained(client).toOpaque(), unsafeBitCast(s, to: OpaquePointer.self), keyboard))
    }
    static func set(_ v: Double) {
        let s = NSSelectorFromString("setBrightness:forKeyboard:")
        guard let client, client.responds(to: s), let m = client.method(for: s) else { return }
        _ = unsafeBitCast(m, to: Set.self)(Unmanaged.passUnretained(client).toOpaque(), unsafeBitCast(s, to: OpaquePointer.self), Float(v), keyboard)
    }
}

@MainActor
enum Keyboard {
    /// When this app last pressed a key, so its own shortcuts are not mistaken for typing.
    private static var lastOwn = 0.0
    static func typing(within s: Double) -> Bool {
        let ago = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        return ago < s && abs(ProcessInfo.processInfo.systemUptime - ago - lastOwn) > 0.08
    }
    static func middleClick() {
        guard let p = CGEvent(source: nil)?.location else { return }
        for t in [CGEventType.otherMouseDown, .otherMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .center)?.post(tap: .cghidEventTap)
        }
    }
    static func scroll(_ pixels: Int, horizontal: Bool) {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: horizontal ? 0 : Int32(pixels), wheel2: horizontal ? Int32(pixels) : 0, wheel3: 0)
        e?.setIntegerValueField(.eventSourceUserData, value: ownEvent)
        e?.post(tap: .cgSessionEventTap)
    }
    static func press(_ k: KeyCombo, times: Int = 1) {
        let src = CGEventSource(stateID: .hidSystemState)
        var f: CGEventFlags = []
        if k.cmd { f.insert(.maskCommand) }
        if k.shift { f.insert(.maskShift) }
        if k.opt { f.insert(.maskAlternate) }
        if k.ctrl { f.insert(.maskControl) }
        if k.fn || k.isArrow { f.insert(.maskSecondaryFn) }
        if k.isArrow { f.insert(.maskNumericPad) }
        for _ in 0..<max(times, 0) {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(k.code), keyDown: down)
                e?.flags = f
                e?.post(tap: .cghidEventTap)
            }
        }
        lastOwn = ProcessInfo.processInfo.systemUptime
    }
    static func press(_ s: String, times: Int = 1) { if let k = KeyCombo(s) { press(k, times: times) } }

    enum Media: Int { case play = 16, next = 17, previous = 18 }
    static func media(_ m: Media) {
        for state in [0xA, 0xB] {      // down, up
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (m.rawValue << 16) | (state << 8), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
