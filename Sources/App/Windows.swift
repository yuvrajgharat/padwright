import AppKit

/// Moves the front window through the Accessibility API.
@MainActor
enum Windows {
    private static func front() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let e = AXUIElementCreateApplication(app.processIdentifier)
        for name in ["AXFocusedWindow", "AXMainWindow"] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v { return (v as! AXUIElement) }
        }
        return nil
    }
    private static func frame(_ w: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?, o = CGPoint.zero, z = CGSize.zero
        guard AXUIElementCopyAttributeValue(w, "AXPosition" as CFString, &p) == .success, let p,
              AXUIElementCopyAttributeValue(w, "AXSize" as CFString, &s) == .success, let s,
              AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }
    private static func set(_ w: AXUIElement, _ r: CGRect) -> Bool {
        var o = r.origin, z = r.size
        guard let p = AXValueCreate(.cgPoint, &o), let s = AXValueCreate(.cgSize, &z) else { return false }
        // Size, place, size: a window near a screen edge refuses to grow until it has moved.
        _ = AXUIElementSetAttributeValue(w, "AXSize" as CFString, s)
        let ok = AXUIElementSetAttributeValue(w, "AXPosition" as CFString, p) == .success
        _ = AXUIElementSetAttributeValue(w, "AXSize" as CFString, s)
        return ok
    }
    /// Usable area of each screen, measured from the top like windows are
    private static func areas() -> [CGRect] {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { flipped($0.visibleFrame, mainHeight: h) }
    }
    private static func home(_ f: CGRect, _ a: [CGRect]) -> Int? {
        func shared(_ r: CGRect) -> CGFloat { let i = r.intersection(f); return i.isNull ? 0 : i.width * i.height }
        return a.indices.max { shared(a[$0]) < shared(a[$1]) }
    }
    static func snap(_ s: Snap) -> Bool {
        let a = areas()
        guard let w = front(), let f = frame(w), let i = home(f, a) else { return false }
        return set(w, snapFrame(s, area: a[i]))
    }
    static func nextDisplay() -> Bool {
        let a = areas()
        guard a.count > 1, let w = front(), let f = frame(w), let i = home(f, a) else { return false }
        return set(w, moved(f, from: a[i], to: a[(i + 1) % a.count]))
    }
}
