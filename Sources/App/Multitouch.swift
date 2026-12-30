import Foundation
import CoreFoundation

// Apple has no public API for finger positions outside your own window, so this loads the
// private MultitouchSupport framework. A macOS update can change it, and it is why an app
// like this can't be on the App Store.

private typealias FrameCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private var frameSink: ((UInt, [Touch], Double) -> Void)?

// One finger is a 96 byte C struct: finger number at 16, state at 20, position (0 to 1) at 32 and 36, contact length at 60.
private let onFrame: FrameCallback = { device, data, count, time, _ in
    var touches: [Touch] = []
    if let data {
        for i in 0..<Int(count) {
            let p = data + i * 96
            let state = p.load(fromByteOffset: 20, as: Int32.self)
            guard state == 3 || state == 4 else { continue }     // making contact, touching
            touches.append(Touch(id: Int(p.load(fromByteOffset: 16, as: Int32.self)),
                                 x: Double(p.load(fromByteOffset: 32, as: Float.self)),
                                 y: Double(p.load(fromByteOffset: 36, as: Float.self)),
                                 size: Double(p.load(fromByteOffset: 60, as: Float.self))))
        }
    }
    frameSink?(UInt(bitPattern: device), touches, time)
    return 0
}

@MainActor
final class Multitouch {
    /// Device, fingers in millimetres, time in seconds
    var onTouches: ((UInt, [Touch], Double) -> Void)?
    private(set) var sizes: [UInt: (w: Double, h: Double)] = [:]
    private var devices: [UnsafeMutableRawPointer] = []
    private var list: CFArray?
    private var actuators: [UInt: UnsafeMutableRawPointer] = [:]
    private let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)

    private func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let lib, let s = dlsym(lib, name) else { return nil }
        return unsafeBitCast(s, to: type)
    }

    /// How many touch devices are connected right now, to notice one being plugged in or removed.
    func connected() -> Int {
        guard let create = symbol("MTDeviceCreateList", (@convention(c) () -> UnsafeMutableRawPointer?).self), let made = create() else { return 0 }
        return CFArrayGetCount(Unmanaged<CFArray>.fromOpaque(made).takeRetainedValue())
    }
    private(set) var listed = 0

    /// Ticks the trackpad itself. The public haptics call is only dependable in the front app. False if unavailable.
    func tick(_ device: UInt, strength: Int) -> Bool {
        guard let a = actuators[device], let actuate = symbol("MTActuatorActuate",
              (@convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32).self) else { return false }
        return actuate(a, [3, 3, 4, 6][min(max(strength, 0), 3)], 0, 0, 0) == 0
    }

    /// Returns the number of trackpads found.
    @discardableResult
    func start() -> Int {
        stop()
        guard let create = symbol("MTDeviceCreateList", (@convention(c) () -> UnsafeMutableRawPointer?).self),
              let register = symbol("MTRegisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, FrameCallback) -> Void).self),
              let run = symbol("MTDeviceStart", (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self),
              let made = create() else { return 0 }
        let family = symbol("MTDeviceGetFamilyID", (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>) -> Int32).self)
        let surface = symbol("MTDeviceGetSensorSurfaceDimensions",
                             (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self)
        let found = Unmanaged<CFArray>.fromOpaque(made).takeRetainedValue()
        listed = CFArrayGetCount(found)
        list = found       // keeps the devices alive

        // Set once and never cleared: the trackpad calls it from its own thread.
        if frameSink == nil { frameSink = { [weak self] device, touches, time in
            DispatchQueue.main.async {
                guard let self, let s = self.sizes[device] else { return }
                self.onTouches?(device, touches.map { Touch(id: $0.id, x: $0.x * s.w, y: $0.y * s.h, size: $0.size) }, time)
            }
        } }
        for i in 0..<CFArrayGetCount(found) {
            guard let raw = CFArrayGetValueAtIndex(found, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            var fam: Int32 = 0
            _ = family?(d, &fam)
            if fam == 112 || fam == 113 { continue }      // Magic Mouse
            var w: Int32 = 0, h: Int32 = 0                // hundredths of a millimetre
            _ = surface?(d, &w, &h)
            let ok = w > 5000 && w < 30000 && h > 3000 && h < 20000
            if surface != nil && !ok { continue }         // Touch Bar and other strips
            sizes[UInt(bitPattern: d)] = ok ? (Double(w) / 100, Double(h) / 100) : (130, 80)
            register(d, onFrame)
            _ = run(d, 0)
            devices.append(d)
            var id: UInt64 = 0
            if let getID = symbol("MTDeviceGetDeviceID", (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32).self),
               let make = symbol("MTActuatorCreateFromDeviceID", (@convention(c) (UInt64) -> UnsafeMutableRawPointer?).self),
               let open = symbol("MTActuatorOpen", (@convention(c) (UnsafeMutableRawPointer) -> Int32).self),
               getID(d, &id) == 0, let a = make(id), open(a) == 0 { actuators[UInt(bitPattern: d)] = a }
        }
        return devices.count
    }

    func stop() {
        if let halt = symbol("MTDeviceStop", (@convention(c) (UnsafeMutableRawPointer) -> Int32).self) { devices.forEach { _ = halt($0) } }
        if let close = symbol("MTActuatorClose", (@convention(c) (UnsafeMutableRawPointer) -> Int32).self) { actuators.values.forEach { _ = close($0) } }
        devices = []; sizes = [:]; actuators = [:]
    }
}
