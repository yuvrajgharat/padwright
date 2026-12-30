import AppKit

/// Marks events this app creates, so it never swallows its own.
let ownEvent: Int64 = 0x5041_4457

/// Keeps the pointer still during a slide and drops stray clicks and scrolls. Needs Accessibility permission.
@MainActor
final class PointerHold {
    private var tap: CFMachPort?
    private var anchor = CGPoint.zero
    private(set) var holding = false
    private var blockClicksUntil = 0.0
    private var droppedDown = false

    var installed: Bool { tap != nil }

    func install() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .scrollWheel]      // no keyboard events: this app never sees what you type
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, info in
            if event.getIntegerValueField(.eventSourceUserData) == ownEvent { return Unmanaged.passUnretained(event) }
            guard let info else { return Unmanaged.passUnretained(event) }
            // The tap is attached to the main run loop, so this always runs on the main thread.
            let drop = MainActor.assumeIsolated { Unmanaged<PointerHold>.fromOpaque(info).takeUnretainedValue().shouldDrop(type) }
            return drop ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func shouldDrop(_ type: CGEventType) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .leftMouseDown, .rightMouseDown:
            droppedDown = holding || now < blockClicksUntil
            return droppedDown
        case .leftMouseUp, .rightMouseUp:
            defer { droppedDown = false }
            return droppedDown          // never swallow the end of a click we let through
        default:
            if holding && type != .scrollWheel { CGWarpMouseCursorPosition(anchor) }
            return holding
        }
    }

    func mark() { if let e = CGEvent(source: nil) { anchor = e.location } }
    func begin() {
        holding = true
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(anchor)
    }
    func end() {
        guard holding else { return }
        holding = false
        CGWarpMouseCursorPosition(anchor)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
    func blockClicks(for seconds: Double) { blockClicksUntil = ProcessInfo.processInfo.systemUptime + seconds }
}
