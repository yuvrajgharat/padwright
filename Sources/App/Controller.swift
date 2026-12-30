import AppKit

/// Connects gestures to actions.
@MainActor
final class Controller {
    var config: Config { didSet { apply() } }
    let context = Context(), clipboard = Clipboard(), hold = PointerHold(), hud = HUD(), pads = Multitouch()
    var onTimerText: ((String?) -> Void)?
    var onDebug: (([Touch], Set<Int>, (w: Double, h: Double), String?) -> Void)?   // used by the live view in Settings
    var onPause: (() -> Void)?
    private(set) var padCount = 0

    private var engines: [UInt: GestureEngine] = [:]
    private var zones: [String: Action] = [:]
    private var slide: Slide?
    private var lastFrame = 0.0
    private var timerEnd: Date?
    private var ticker: Timer?, watchdog: Timer?
    private var beats = 0
    private var tickDevice: UInt = 0

    private struct Slide {
        var device: UInt, edge: Edge, action: Action, length: Double, step: Stepper
        var limit = 1.0
        var level = 0.0, travel = 0.0, index = 0
        var display: CGDirectDisplayID = 0
        var clips: [Clip] = []
        var apps: [NSRunningApplication] = []
    }

    init(config: Config) { self.config = config }

    func start() {
        context.onChange = { [weak self] in self?.apply() }
        context.start()
        clipboard.start()
        pads.onTouches = { [weak self] in self?.frame($0, $1, $2) }
        restartPads()
        apply()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.beats += 1
                if self.slide == nil, self.beats % 10 == 0, self.pads.connected() != self.pads.listed { self.restartPads(); return }
                // If the trackpad goes quiet mid-slide, never leave the pointer frozen.
                guard self.slide != nil, ProcessInfo.processInfo.systemUptime - self.lastFrame > 1.5 else { return }
                self.cancelAll()
            }
        }
    }

    func restartPads() { cancelAll(); engines = [:]; padCount = pads.start(); apply() }

    func cancelAll() {
        for d in Array(engines.keys) { for e in engines[d]?.reset() ?? [] { handle(e, d) } }
    }

    private func apply() {
        Brightness.useDDC = config.ddc
        zones = config.paused ? [:] : config.zones(bundleID: context.bundleID, host: context.host)
        context.needsSites = !config.paused && config.profiles.contains { $0.type == "site" }
        clipboard.allowConcealed = config.recordConcealed
        clipboard.enabled = !config.paused && config.profiles.contains { $0.zones.values.contains { $0.kind == "clipboard" } }
        clipboard.history.limit = max(config.clipLimit, 1)
        clipboard.history.trim()
        for d in pads.sizes.keys {
            var e = engines[d] ?? GestureEngine()
            let s = pads.sizes[d] ?? (130, 80)
            e.width = s.w; e.height = s.h
            e.band = config.band; e.cornerSize = config.cornerSize; e.fineFactor = config.fineFactor
            e.palmSize = config.palmSize; e.sideArea = config.sideArea
            e.slideEdges = Set(Edge.allCases.filter { zones["slide." + $0.rawValue] != nil })
            e.swipeEdges = Set(Edge.allCases.filter { zones["swipe." + $0.rawValue] != nil })
            e.tapZones = Set(TapZone.allCases.filter { zones["tap." + $0.rawValue] != nil })
            e.fingerTaps = Set([(3, "tap.three"), (4, "tap.four")].filter { zones[$0.1] != nil }.map { $0.0 })
            e.tipTaps = zones["tap.tipl"] != nil || zones["tap.tipr"] != nil
            engines[d] = e
        }
    }

    private func blocked() -> Bool {
        if NSEvent.pressedMouseButtons != 0 { return true }
        if config.typingGuard, Keyboard.typing(within: 0.5) { return true }
        let need: [String: NSEvent.ModifierFlags] = ["fn": .function, "opt": .option, "ctrl": .control, "cmd": .command]
        if let k = need[config.holdKey], !NSEvent.modifierFlags.contains(k) { return true }
        return false
    }

    func frame(_ device: UInt, _ touches: [Touch], _ time: Double) {
        lastFrame = ProcessInfo.processInfo.systemUptime
        // Copied out and back so that an action which changes the settings can never touch the engine mid-frame.
        guard var engine = engines[device] else { return }
        let events = hold.installed ? engine.feed(touches, at: time, blocked: !touches.isEmpty && blocked(),
                                                  fine: slide != nil && NSEvent.modifierFlags.isSuperset(of: [.shift, .option])) : []
        engines[device] = engine
        tickDevice = device
        if let onDebug {
            let named = events.last { if case .slideMoved = $0 { return false }; return $0 != .possible && $0 != .armed }
            onDebug(touches, engine.palms, pads.sizes[device] ?? (130, 80), named.map { "\($0)" })
        }
        for e in events { handle(e, device) }
    }

    private func tick(_ strong: Bool = false) {
        guard config.haptic > 0 else { return }
        if !pads.tick(tickDevice, strength: strong ? 3 : config.haptic) { NSHapticFeedbackManager.defaultPerformer.perform(strong ? .levelChange : .alignment, performanceTime: .now) }
    }

    private func handle(_ e: GestureEvent, _ device: UInt) {
        switch e {
        case .possible: if slide == nil { hold.mark() }
        case .armed: hold.blockClicks(for: 0.45)
        case .doubleTap(let c): if let a = zones["tap." + c.rawValue] { tick(true); run(a) }
        case .fingerTap(let n): if let a = zones[n == 3 ? "tap.three" : "tap.four"] { run(a) }
        case .tipTap(let right): if let a = zones[right ? "tap.tipr" : "tap.tipl"] { tick(); run(a) }
        case .swipe(let g): if let a = zones["swipe." + g.rawValue] { tick(true); run(a) }
        case .slideBegan(let g):
            guard slide == nil, let a = zones["slide." + g.rawValue] else { return }
            begin(g, a, device)
        case .slideMoved(_, let mm): if slide?.device == device { move(mm) }
        case .slideEnded: if slide?.device == device { finish(true) }
        case .slideCancelled: if slide?.device == device { finish(false) }
        }
    }

    // MARK: Slides

    private func begin(_ g: Edge, _ a: Action, _ device: UInt) {
        let sizes: [String: Double] = ["clipboard": 9, "apps": 9, "track": 25, "seek": 6, "zoom": 8, "tabs": 12, "desktops": 22, "undo": 9, "window": 14, "scroll": 0.5]
        let size = sizes[a.kind] ?? Double(a.params["step"] ?? "") ?? 8
        let pad = pads.sizes[device] ?? (130, 80)
        var s = Slide(device: device, edge: g, action: a, length: g.isHorizontal ? pad.w : pad.h, step: Stepper(size: size))
        func unavailable(_ why: String) { hud.show(.note(symbol: "exclamationmark.triangle", title: "Not available", detail: why), edge: g, hideAfter: 1.2) }
        switch a.kind {
        case "volume", "mic":
            guard let v = Audio.get(input: a.kind == "mic") else { return unavailable("This audio device has no level control") }
            s.level = v; s.limit = a.kind == "volume" && config.headphoneLimit < 1 && Audio.onHeadphones() ? config.headphoneLimit : 1
        case "brightness": s.display = Brightness.displayUnderPointer(); s.level = Brightness.get(s.display)
        case "keylight":
            guard let v = KeyLight.get() else { return unavailable("No keyboard light found") }
            s.level = v
        case "clipboard":
            clipboard.check()
            s.clips = clipboard.history.clips; s.index = -1
            if s.clips.isEmpty { return unavailable("Nothing copied yet") }
        case "apps": s.apps = context.switchable()
        default: break
        }
        slide = s
        hold.begin()
        tick(true)
        draw()
    }

    private func move(_ mm: Double) {
        guard var s = slide else { return }
        s.travel += mm
        let steps = s.step.add(mm)
        switch s.action.kind {
        case "volume", "mic", "brightness", "keylight":
            let old = s.level
            s.level = min(max(old + mm / (s.length * 0.8), 0), s.limit)
            switch s.action.kind {
            case "brightness": Brightness.set(s.level, s.display)
            case "keylight": KeyLight.set(s.level)
            default: Audio.set(s.level, input: s.action.kind == "mic")
            }
            if Int(old * 16) != Int(s.level * 16) || (s.level != old && (s.level == 0 || s.level == s.limit)) { tick(s.level == 0 || s.level == s.limit) }
        case "timer":
            let m = timerMinutes(fraction: abs(s.travel) / s.length)
            if m != s.index { tick() }
            s.index = m
        case "clipboard", "apps":
            let n = s.action.kind == "apps" ? s.apps.count : s.clips.count
            let next = min(max(s.index + steps, s.action.kind == "apps" ? 0 : -1), n - 1)
            if next != s.index { tick() }
            s.index = next
        case "window":
            let next = min(max(s.index + steps, -3), 3)
            if next != s.index { tick() }
            s.index = next
        case "scroll": if steps != 0 { Keyboard.scroll(steps * 7, horizontal: s.edge.isHorizontal) }
        case "track": if steps != 0 { tick(); for _ in 0..<abs(steps) { Keyboard.media(steps > 0 ? .next : .previous) } }
        default:
            let k = pair(s.action)
            if steps != 0 { tick(); Keyboard.press(steps > 0 ? k.fwd : k.back, times: abs(steps)) }
        }
        slide = s
        draw()
    }

    private func pair(_ a: Action) -> (back: String, fwd: String, label: String) {
        switch a.kind {
        case "seek": return ("left", "right", "Position")
        case "zoom": return ("cmd+-", "cmd+=", "Zoom")
        case "tabs": return ("ctrl+shift+tab", "ctrl+tab", "Tabs")
        case "desktops": return ("ctrl+left", "ctrl+right", "Desktops")
        case "undo": return ("cmd+z", "cmd+shift+z", "Undo or redo")
        default: return (a.params["back"] ?? "", a.params["fwd"] ?? "", a.params["label"] ?? "Keys")
        }
    }

    private func draw() {
        guard let s = slide, config.hud || ["clipboard", "apps", "timer", "window"].contains(s.action.kind) else { return }
        let arrow = s.travel >= 0 ? (s.edge.isHorizontal ? "Forward" : "Up") : (s.edge.isHorizontal ? "Back" : "Down")
        switch s.action.kind {
        case "volume": hud.show(.level(symbol: s.level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", title: s.limit < 1 && s.level == s.limit ? "Headphone limit" : "Volume", value: s.level), edge: s.edge)
        case "mic": hud.show(.level(symbol: "mic.fill", title: "Microphone", value: s.level), edge: s.edge)
        case "brightness": hud.show(.level(symbol: "sun.max.fill", title: "Brightness", value: s.level), edge: s.edge)
        case "keylight": hud.show(.level(symbol: "light.max", title: "Keyboard light", value: s.level), edge: s.edge)
        case "clipboard": hud.show(.clips(s.clips, s.index), edge: s.edge)
        case "apps": hud.show(.apps(s.apps, s.index), edge: s.edge)
        case "window": hud.show(.window(Snap.pick(s.index, horizontal: s.edge.isHorizontal)), edge: s.edge)
        case "scroll": break
        case "timer": hud.show(.note(symbol: "timer", title: s.index == 0 ? "No timer" : Self.spell(s.index), detail: "Lift to start"), edge: s.edge)
        case "track": hud.show(.note(symbol: "forward.end.fill", title: "Track", detail: arrow), edge: s.edge)
        default: hud.show(.note(symbol: "slider.horizontal.3", title: pair(s.action).label, detail: arrow), edge: s.edge)
        }
    }

    private func finish(_ done: Bool) {
        guard let s = slide else { return }
        slide = nil
        hold.end()
        hud.hide(after: ["clipboard", "apps", "window"].contains(s.action.kind) ? 0 : 0.5)
        guard done else { return }
        switch s.action.kind {
        case "clipboard": if s.clips.indices.contains(s.index) { clipboard.paste(s.clips[s.index]) }
        case "apps":
            if s.index > 0, s.apps.indices.contains(s.index), let u = s.apps[s.index].bundleURL {
                NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
        case "window": if let q = Snap.pick(s.index, horizontal: s.edge.isHorizontal), !Windows.snap(q) { cannotMove() }
        case "timer": if s.index > 0 { startTimer(minutes: s.index) }
        default: break
        }
    }

    private func cannotMove() { hud.show(.note(symbol: "macwindow", title: "Can't move this window", detail: "The app doesn't allow it"), edge: nil, hideAfter: 1.2) }

    // MARK: One-shot actions

    private func run(_ a: Action) {
        let p = a.params
        func note(_ sym: String, _ t: String, _ d: String = "") { hud.show(.note(symbol: sym, title: t, detail: d), edge: nil, hideAfter: 0.9) }
        switch a.kind {
        case "playpause": Keyboard.media(.play)
        case "mute", "micmute":
            let mic = a.kind == "micmute"
            guard let m = Audio.muted(input: mic) else { return note("exclamationmark.triangle", "Not available", "This device can't be muted") }
            Audio.setMuted(!m, input: mic)
            note(mic ? (m ? "mic.fill" : "mic.slash.fill") : (m ? "speaker.wave.2.fill" : "speaker.slash.fill"), m ? "Sound on" : "Muted", mic ? "Microphone" : "Speakers")
        case "press": Keyboard.press(p["keys"] ?? ""); note("keyboard", p["label"].flatMap { $0.isEmpty ? nil : $0 } ?? p["keys"] ?? "")
        case "middle": Keyboard.middleClick()
        case "next": Keyboard.media(.next)
        case "previous": Keyboard.media(.previous)
        case "snap": if let q = Snap(rawValue: p["to"] ?? ""), !Windows.snap(q) { cannotMove() }
        case "display": if !Windows.nextDisplay() { note("display.2", "No other display", "Or this window can't be moved") }
        case "mission", "desktop":
            let q = Process()
            q.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            q.arguments = ["-a", "Mission Control"] + (a.kind == "desktop" ? ["--args", "1"] : [])
            try? q.run()
        case "lock": Keyboard.press("cmd+ctrl+q")
        case "lastapp":
            let list = context.switchable()
            if list.count > 1, let u = list[1].bundleURL { NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil) }
        case "pasteplain": if !clipboard.pastePlain() { note("doc.on.clipboard", "No text to paste") }
        case "pause": onPause?()
        case "screenshot": Keyboard.press("cmd+shift+4")
        case "record": Keyboard.press("cmd+shift+5")
        case "notifications": Keyboard.press("fn+n")
        case "app":
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p["bundle"] ?? "") {
                NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            } else { note("questionmark.app", "App not found", p["bundle"] ?? "") }
        case "url":
            var t = (p["url"] ?? "").trimmingCharacters(in: .whitespaces)
            if !t.contains("://") { t = "https://" + t }
            guard let u = URL(string: t), u.host != nil else { return note("link", "Check the web address", t) }
            if let b = p["bundle"], !b.isEmpty, let browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
                NSWorkspace.shared.open([u], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            } else { _ = NSWorkspace.shared.open(u) }
        case "shortcut":
            let q = Process()
            q.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            q.arguments = ["run", p["name"] ?? ""]
            do { try q.run(); note("bolt.fill", p["name"] ?? "", "Shortcut started") } catch { note("exclamationmark.triangle", "Shortcut didn't start") }
        default: break
        }
    }

    // MARK: Timer

    static func spell(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min" }

    func startTimer(minutes: Int) {
        ticker?.invalidate()
        timerEnd = Date().addingTimeInterval(Double(minutes * 60))
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickTimer() } }
        tickTimer()
    }
    var isTiming: Bool { timerEnd != nil }
    func stopTimer() { ticker?.invalidate(); ticker = nil; timerEnd = nil; onTimerText?(nil) }
    private func tickTimer() {
        guard let timerEnd else { return }
        let left = Int(timerEnd.timeIntervalSinceNow.rounded(.up))
        if left <= 0 {
            stopTimer()
            for i in 0..<3 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.2) { NSSound(named: "Glass")?.play() } }
            hud.show(.note(symbol: "bell.fill", title: "Time's up", detail: "Your timer has finished"), edge: nil, hideAfter: 6)
        } else {
            onTimerText?(left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60))
        }
    }
}
