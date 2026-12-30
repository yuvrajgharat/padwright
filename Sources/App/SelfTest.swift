import AppKit
import WebKit

/// `Padwright --selftest <folder>` checks the parts that need a real Mac and saves pictures of them.
/// It asks for no permission and puts every level back as it found it.
@MainActor
enum SelfTest {
    private static var loader: Loader?
    static func run(_ folder: String) {
        let dir = URL(fileURLWithPath: folder)
        func save(_ rep: NSBitmapImageRep?, _ name: String) {
            let ok = (try? rep?.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))) != nil
            print("\(name): \(ok ? "drawn" : "FAILED")")
        }
        let clips = ["Invoice total 1,25,000", "https://example.com/report", "Meeting moved to Friday at 11", "=SUM(B2:B14)", "Fifth"].map {
            Clip(items: [["public.utf8-plain-text": Data($0.utf8)]], text: $0, source: "Notes") }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let shots: [(String, HUDContent)] = [("hud-level", .level(symbol: "speaker.wave.2.fill", title: "Volume", value: 0.62)),
            ("hud-note", .note(symbol: "timer", title: "25 min", detail: "Lift to start")), ("hud-clips", .clips(clips, 1)),
            ("hud-window", .window(.righttwothirds)), ("hud-apps", .apps(apps, min(1, apps.count - 1)))]
        for (name, c) in shots {
            let v = HUDView(frame: CGRect(origin: .zero, size: HUD.size(c)))
            v.content = c
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
            save(rep, name)
        }
        for s in ["speaker.slash.fill", "mic.fill", "mic.slash.fill", "sun.max.fill", "light.max", "forward.end.fill", "slider.horizontal.3", "bell.fill",
                  "macwindow", "display.2", "doc.on.clipboard", "exclamationmark.triangle", "questionmark.app", "bolt.fill", "keyboard", "link", "rectangle.inset.filled"]
        where NSImage(systemSymbolName: s, accessibilityDescription: nil) == nil { print("symbol \(s): MISSING") }

        // Writing each level back at its current value proves control works without changing anything
        if let v = Audio.get(input: true) { Audio.set(v, input: true); print("microphone: \(abs((Audio.get(input: true) ?? 9) - v) < 0.02 ? "ok" : "FAILED")") }
        if let v = Audio.get(input: false) { let m = Audio.muted(input: false); if m != true { Audio.set(v, input: false) }; print("volume: \(Int(v * 100))%") } else { print("volume: this output has no level control") }
        let id = CGMainDisplayID(), b = Brightness.get(id); Brightness.set(b, id); print("brightness: \(abs(Brightness.get(id) - b) < 0.03 ? "ok" : "FAILED")")
        if let k = KeyLight.get() { KeyLight.set(k); print("keyboard light: \(abs((KeyLight.get() ?? 9) - k) < 0.05 ? "ok" : "FAILED")") }
        if CommandLine.arguments.contains("--full-brightness"), MonitorLink.shared.level(.brightness) != nil { _ = MonitorLink.shared.set(1, .brightness); usleep(500_000) }
        for _ in 0..<3 { for (n, c) in [("monitor brightness", MonitorControl.brightness), ("monitor volume", .volume)] {
            guard let v = MonitorLink.shared.level(c) else { print("\(n): no answer"); continue }
            let near = v > 0.5 ? v - 0.03 : v + 0.03            // a small step away and back again
            _ = MonitorLink.shared.set(near, c); usleep(400_000)
            let changed = MonitorLink.shared.level(c)
            _ = MonitorLink.shared.set(v, c); usleep(400_000)
            let back = MonitorLink.shared.level(c)
            print("\(n): \(Int((v * 100).rounded()))% to \(Int(((changed ?? 0) * 100).rounded()))% and back to \(Int(((back ?? 0) * 100).rounded()))%, \(changed != v && back == v ? "ok" : "FAILED")")
        } }
        let pads = Multitouch(); print("trackpads: \(pads.start())")
        for d in pads.sizes.keys { print("  tick \(pads.tick(d, strength: 2) ? "ok" : "not available, using the standard one")") }
        pads.stop()
        print("seconds since last key: \(Int(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)))")

        let controller = Controller(config: .standard)
        loader = Loader(controller) { image in
            save(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }, "settings")
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { print("settings: FAILED to load"); exit(1) }
    }
    @MainActor private final class Loader: NSObject {
        let settings: SettingsWindow
        init(_ c: Controller, done: @escaping (NSImage) -> Void) {
            settings = SettingsWindow(controller: c) { _ in }
            super.init()
            settings.prepare()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [settings] in settings.snapshot(done) }
        }
    }
}
