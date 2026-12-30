import Foundation
var fails = 0, n = 0
func check(_ c: Bool, _ m: @autoclosure () -> String, line: Int = #line) { n += 1; if !c { fails += 1; if fails < 30 { print("FAIL line \(line): \(m())") } } }
func engine() -> GestureEngine { var e = GestureEngine(); e.slideEdges = Set(Edge.allCases); e.swipeEdges = [.left]; e.tapZones = [.tr, .bottom]; return e }
typealias P = (Double, Double)
func drag(_ e: inout GestureEngine, _ a: P, _ b: P, t0: Double = 0, dt: Double = 0.01, lift: Bool = true, others: [Touch] = [], size: Double = 8, blocked: Bool = false) -> [GestureEvent] {
    let k = max(Int(hypot(b.0 - a.0, b.1 - a.1)), 1); var o: [GestureEvent] = []
    for i in 0...k { let f = Double(i) / Double(k); o += e.feed([Touch(id: 1, x: a.0 + (b.0 - a.0) * f, y: a.1 + (b.1 - a.1) * f, size: size)] + others, at: t0 + Double(i) * dt, blocked: blocked) }
    if lift { o += e.feed(others, at: t0 + Double(k + 1) * dt, blocked: blocked) }
    return o
}
func travel(_ v: [GestureEvent]) -> Double { v.reduce(0) { if case .slideMoved(_, let d) = $1 { return $0 + d }; return $0 } }

// Slides
for (edge, a, b) in [(Edge.right, (128.0, 20.0), (128.0, 60.0)), (.left, (2, 20), (2, 60)), (.top, (30, 78), (70, 78)), (.bottom, (30, 2), (70, 2))] {
    var e = engine(); let v = drag(&e, a, b)
    check(v.contains(.slideBegan(edge)) && v.last == .slideEnded(edge), "\(edge) slides")
    check(abs(travel(v) - 36) < 0.01, "\(edge) travel \(travel(v))")
    var r = engine(); check(abs(travel(drag(&r, b, a)) + 36) < 0.01, "\(edge) reverse")
    var p = engine(); check(drag(&p, a, b, blocked: true).isEmpty, "\(edge) quiet while typing")
    var q = engine(); check(drag(&q, a, b, size: 25).isEmpty, "\(edge) ignores a palm")
}
do { var e = engine(); check(drag(&e, (60, 40), (128, 40)).isEmpty, "arriving at an edge from the middle") }
do { var e = engine(); check(drag(&e, (60, 20), (60, 60)).isEmpty, "middle") }
do { var e = engine(); check(drag(&e, (2, 40), (40, 40)) == [.possible, .swipe(.left)], "swipe in") }
do { var e = engine(); check(drag(&e, (2, 40), (40, 40), dt: 0.05) == [.possible], "slow inward move") }
do { var e = engine(); check(drag(&e, (128, 40), (80, 40)) == [.possible], "swipe off on right") }
do { var e = engine(); e.slideEdges = [.top]; check(drag(&e, (128, 20), (128, 60)).isEmpty, "disabled edge") }
do { var e = engine(); check(drag(&e, (128, 78), (128, 40)).contains(.slideBegan(.right)), "corner down")
     var f = engine(); check(drag(&f, (128, 78), (80, 78)).contains(.slideBegan(.top)), "corner across") }
do { var e = engine(); e.sideArea = 0.5; check(drag(&e, (128, 60), (128, 75)).isEmpty, "above the active part")
     check(drag(&e, (128, 20), (128, 70), t0: 1).contains(.slideBegan(.right)), "starts in the active part") 
     check(drag(&e, (30, 78), (70, 78), t0: 3).contains(.slideBegan(.top)), "top edge unaffected") }
do { // a thumb already resting on the pad does not stop a slide or slow it down
    var e = engine(); let thumb = Touch(id: 9, x: 60, y: 20)
    for i in 0...40 { _ = e.feed([thumb], at: Double(i) / 100) }
    check(abs(travel(drag(&e, (128, 20), (128, 60), t0: 0.5, others: [thumb])) - 36) < 0.01, "resting thumb") }
do { // a finger resting on an edge for a while must not turn into a slide
    var e = engine(); for i in 0...100 { _ = e.feed([Touch(id: 1, x: 60, y: 2)], at: Double(i) / 100) }
    check(!drag(&e, (60, 2), (90, 2), t0: 1.02).contains(.slideBegan(.bottom)), "resting finger moved") }
do { // palm next to a real slide
    var e = engine(); check(abs(travel(drag(&e, (128, 20), (128, 60), others: [Touch(id: 9, x: 20, y: 10, size: 30)])) - 36) < 0.01, "palm beside") }
do { // finger flattens during the slide
    var e = engine(); _ = drag(&e, (128, 20), (128, 30), lift: false)
    check(abs(travel(e.feed([Touch(id: 1, x: 128, y: 40, size: 25)], at: 1)) - 10) < 0.01, "flattened finger keeps sliding") }
do { // two finger scroll beginning at the edge
    var e = engine(); var v = e.feed([Touch(id: 1, x: 128, y: 20)], at: 0)
    for i in 1...30 { v += e.feed([Touch(id: 1, x: 128, y: 20 + Double(i)), Touch(id: 2, x: 110, y: 20 + Double(i))], at: Double(i) / 100) }
    check(v == [.possible], "scroll untouched \(v)") }
do { var e = engine(); _ = drag(&e, (128, 20), (128, 30), lift: false)
    check(abs(travel(e.feed([Touch(id: 1, x: 128, y: 40)], at: 0.5, fine: true)) - 3.5) < 0.01, "fine key")
    check(abs(travel(e.feed([Touch(id: 1, x: 128, y: 50), Touch(id: 2, x: 50, y: 40)], at: 1)) - 3.5) < 0.01, "fine finger")
    check(e.feed([Touch(id: 1, x: 128, y: 50), Touch(id: 2, x: 5, y: 4), Touch(id: 3, x: 6, y: 4)], at: 1.1) == [.slideCancelled(.right)], "three cancels")
    check(e.feed([Touch(id: 1, x: 128, y: 70)], at: 1.2).isEmpty, "stays cancelled") }
do { var e = engine(); _ = drag(&e, (128, 20), (128, 30), lift: false); check(e.reset() == [.slideCancelled(.right)] && !e.isSliding && e.reset().isEmpty, "reset") }
do { var e = engine(); _ = drag(&e, (128, 20), (128, 30), lift: false); check(abs(travel(e.feed([Touch(id: 1, x: 128, y: 40)], at: 0.3, blocked: true)) - 10) < 0.01, "a key press does not break a running slide") }

// Taps
func tap(_ e: inout GestureEngine, _ t: Double, _ x: Double = 126, _ y: Double = 76, hold: Double = 0.08) -> [GestureEvent] { e.feed([Touch(id: 1, x: x, y: y)], at: t) + e.feed([], at: t + hold) }
do { var e = engine(); check(tap(&e, 0) == [.possible], "one tap"); check(tap(&e, 0.25) == [.possible, .armed, .doubleTap(.tr)], "double tap"); check(tap(&e, 0.5) == [.possible], "third starts again") }
do { var e = engine(); _ = tap(&e, 0); check(!tap(&e, 0.6).contains(.doubleTap(.tr)), "too slow") }
do { var e = engine(); _ = tap(&e, 0); _ = tap(&e, 0.12, 60, 40); check(!tap(&e, 0.25).contains(.doubleTap(.tr)), "tap elsewhere resets") }
do { var e = engine(); _ = tap(&e, 0); check(!tap(&e, 0.2, hold: 0.5).contains(.doubleTap(.tr)), "long press") }
do { var e = engine(); _ = tap(&e, 0, 65, 3); check(tap(&e, 0.2, 65, 3).contains(.doubleTap(.bottom)), "bottom middle") }
do { var e = engine(); e.slideEdges = []; e.swipeEdges = []; _ = tap(&e, 0, 65, 77); check(tap(&e, 0.2, 65, 77).isEmpty, "top middle off") }
func multi(_ e: inout GestureEngine, _ k: Int, hold: Double = 0.12, drift: Double = 0, size: Double = 8) -> [GestureEvent] {
    var v: [GestureEvent] = []
    for i in 1...k { v += e.feed((1...i).map { Touch(id: $0, x: 40 + Double($0) * 12, y: 40, size: size) }, at: Double(i) * 0.012) }
    v += e.feed((1...k).map { Touch(id: $0, x: 40 + Double($0) * 12 + drift, y: 40, size: size) }, at: hold)
    for i in stride(from: k - 1, through: 0, by: -1) { v += e.feed(i == 0 ? [] : (1...i).map { Touch(id: $0, x: 40 + Double($0) * 12 + drift, y: 40, size: size) }, at: hold + Double(k - i) * 0.01) }
    return v }
do { var e = engine(); e.fingerTaps = [3, 4]; check(multi(&e, 3) == [.fingerTap(3)], "three"); check(multi(&e, 4) == [.fingerTap(4)], "four"); check(multi(&e, 2).isEmpty && multi(&e, 5).isEmpty, "two and five")
     check(multi(&e, 3, drift: 10).isEmpty, "three finger swipe"); check(multi(&e, 3, hold: 0.6).isEmpty, "three finger rest"); check(multi(&e, 3, size: 30).isEmpty, "palms") }
func tipTap(_ e: inout GestureEngine, _ x: Double, rest: Double = 0.3, hold: Double = 0.08, slide: Double = 0) -> [GestureEvent] {
    let a = Touch(id: 1, x: 60, y: 40); var v: [GestureEvent] = []; for i in 0...Int(rest * 100) { v += e.feed([a], at: Double(i) / 100) }
    v += e.feed([a, Touch(id: 2, x: x, y: 42)], at: rest + 0.01); v += e.feed([a, Touch(id: 2, x: x, y: 42 + slide)], at: rest + 0.03)
    return v + e.feed([a], at: rest + 0.01 + hold) + e.feed([], at: 2) }
do { var e = engine(); e.tipTaps = true; check(tipTap(&e, 80) == [.armed, .tipTap(true)], "tip right"); check(tipTap(&e, 40) == [.armed, .tipTap(false)], "tip left")
     check(!tipTap(&e, 80, rest: 0.05).contains(.tipTap(true)), "ordinary two finger tap"); check(!tipTap(&e, 80, slide: 8).contains(.tipTap(true)), "scroll"); check(!tipTap(&e, 80, hold: 0.5).contains(.tipTap(true)), "held")
     e.tipTaps = false; check(tipTap(&e, 80).isEmpty, "tip off") }

// Random input: whatever happens, slides are well formed and nothing stays stuck
var rng = SystemRandomNumberGenerator()
func rnd(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &rng) }
var began = 0
for run in 0..<4000 {
    var e = engine(); e.tapZones = Set(TapZone.allCases); e.swipeEdges = Set(Edge.allCases); e.fingerTaps = [3, 4]; e.tipTaps = true
    var open: Edge?, t = 0.0, f: [Touch] = []
    for _ in 0..<150 {
        t += rnd(0.004, 0.03)
        if Double.random(in: 0...1) < 0.12, f.count < 5 { f.append(Touch(id: Int.random(in: 1...9), x: rnd(0, 130), y: rnd(0, 80), size: rnd(5, 24))); if Set(f.map { $0.id }).count < f.count { f.removeLast() } }
        if Double.random(in: 0...1) < 0.08, !f.isEmpty { f.remove(at: Int.random(in: 0..<f.count)) }
        for i in f.indices { f[i].x = min(max(f[i].x + rnd(-3, 3), 0), 130); f[i].y = min(max(f[i].y + rnd(-3, 4), 0), 80) }
        for ev in e.feed(f, at: t, blocked: Double.random(in: 0...1) < 0.05, fine: Bool.random()) {
            switch ev {
            case .slideBegan(let g): check(open == nil, "run \(run) nested"); open = g; began += 1
            case .slideMoved(let g, let d): check(open == g && d.isFinite, "run \(run) stray move")
            case .slideEnded(let g), .slideCancelled(let g): check(open == g, "run \(run) stray end"); open = nil
            default: break } }
        check(e.isSliding == (open != nil), "run \(run) state")
    }
    for ev in e.feed([], at: t + 1) { if case .slideEnded = ev { open = nil } }
    check(open == nil && !e.isSliding, "run \(run) stuck")
}
check(began > 200, "random input did slide: \(began)")

// Everyday use with every zone on: noisy pointer moves, scrolls and typing palms must not trigger; real slides must
func noisy(_ a: P, _ b: P, secs: Double, ids: [Int], sizes: Double, e: inout GestureEngine, t0: Double, blocked: Bool = false) -> [GestureEvent] {
    var v: [GestureEvent] = []; let k = Int(secs * 100)
    for i in 0...k { let f = Double(i) / Double(k), s = f * f * (3 - 2 * f)
        v += e.feed(ids.enumerated().map { Touch(id: $1, x: a.0 + (b.0 - a.0) * s + Double($0) * 16 + rnd(-0.15, 0.15), y: a.1 + (b.1 - a.1) * s + rnd(-0.15, 0.15), size: sizes + rnd(-1, 1)) }, at: t0 + Double(i) / 100, blocked: blocked) }
    return v + e.feed([], at: t0 + secs + 0.01) }
func acts(_ v: [GestureEvent]) -> Bool { v.contains { switch $0 { case .slideBegan, .swipe, .doubleTap, .fingerTap, .tipTap: return true; default: return false } } }
var bad = [0, 0, 0, 0], hit = 0; let trials = 5000
for _ in 0..<trials {
    var e = GestureEngine(); e.slideEdges = Set(Edge.allCases); e.tapZones = [.tl, .tr]; e.fingerTaps = [3]
    if acts(noisy((rnd(12, 118), rnd(8, 72)), (rnd(3, 127), rnd(3, 77)), secs: rnd(0.1, 0.8), ids: [1], sizes: 8, e: &e, t0: 0)) { bad[0] += 1 }
    if acts(noisy((rnd(1, 110), rnd(5, 75)), (rnd(1, 110), rnd(5, 75)), secs: rnd(0.2, 0.8), ids: [2, 3], sizes: 8, e: &e, t0: 2)) { bad[1] += 1 }
    if acts(noisy((rnd(5, 125), rnd(0, 8)), (rnd(5, 125), rnd(0, 8)), secs: rnd(0.1, 1), ids: [4], sizes: 24, e: &e, t0: 4)) { bad[2] += 1 }
    if acts(noisy((rnd(5, 125), rnd(0, 5)), (rnd(5, 125), rnd(0, 5)), secs: rnd(0.1, 1), ids: [5], sizes: 9, e: &e, t0: 6, blocked: true)) { bad[3] += 1 }
    let x = 130 - rnd(0.5, 4), y = rnd(5, 40)
    if noisy((x, y), (x - rnd(-0.5, 3), y + rnd(15, 38)), secs: rnd(0.15, 0.9), ids: [6], sizes: 9, e: &e, t0: 8).contains(.slideBegan(.right)) { hit += 1 }
}
print("Simulated use, \(trials) each: false triggers from pointer moves \(bad[0]), scrolls \(bad[1]), palms \(bad[2]), typing \(bad[3]); real slides recognised \(hit)")
check(bad == [0, 0, 0, 0], "false triggers \(bad)"); check(Double(hit) / Double(trials) > 0.99, "recognised \(hit)")

// Small parts
var s = Stepper(size: 8); check(s.add(7) == 0 && s.add(2) == 1 && s.add(-10) == -1 && s.add(25) == 3, "stepper")
check(timerMinutes(fraction: 0) == 0 && timerMinutes(fraction: 0.8) == 180 && timerMinutes(fraction: 5) == 180 && timerMinutes(fraction: -1) == 0, "timer ends")
check(KeyCombo("cmd+shift+]")?.code == 30 && KeyCombo("num+")?.code == 69 && KeyCombo("cmd+=")?.code == 24 && KeyCombo("bogus") == nil && KeyCombo("cmd+") == nil && KeyCombo("") == nil, "parse")
let c = Config.standard
for p in c.profiles { for a in p.zones.values { for k in ["back", "fwd", "keys"] { if let v = a.params[k] { check(KeyCombo(v) != nil, "\(p.name) \(v)") } } } }
check(Set(c.profiles.map { $0.id }).count == c.profiles.count, "unique profiles")
check(c.zones(bundleID: "com.google.Chrome", host: "www.youtube.com")["slide.bottom"]?.kind == "seek" && c.zones(bundleID: "com.google.Chrome", host: "notyoutube.com")["slide.bottom"]?.kind == "tabs", "sites")
var off = c; off.profiles[1].zones["slide.right"] = Action.none; off.profiles[3].paused = true
check(off.zones(bundleID: nil, host: "youtube.com")["slide.right"] == nil && off.zones(bundleID: nil, host: nil)["slide.right"] != nil, "off in one profile")
check(off.zones(bundleID: off.profiles[3].value, host: nil).isEmpty && !off.zones(bundleID: "other", host: nil).isEmpty, "paused in one app")
check(Config.read(try! JSONEncoder().encode(c)) == c, "round trip")
let old = #"{"profiles":[{"id":"global","name":"Everywhere","type":"global","value":"","zones":{"slide.top":{"kind":"timer","params":{}}}}],"band":99,"haptics":true,"clipLimit":0}"#
let r = Config.read(Data(old.utf8)); check(r?.band == 10 && r?.clipLimit == 1 && r?.typingGuard == true && r?.profiles.count == 1 && r?.profiles[0].zones["slide.top"]?.kind == "timer", "older file")
check(Config.read(Data("[]".utf8)) == nil && Config.read(Data("{".utf8)) == nil && Config.read(Data(#"{"profiles":3}"#.utf8)) == nil, "broken file"); check(Config.read(Data(#"{"profiles":[]}"#.utf8))?.profiles.first?.type == "global", "global restored")

func clip(_ t: String) -> Clip { Clip(items: [["public.utf8-plain-text": Data(t.utf8)]], text: t) }
var h = ClipHistory(); h.limit = 3; for t in ["a", "b", "c", "a", "d"] { h.add(clip(t)) }
check(h.clips.map { $0.text! } == ["d", "a", "c"], "history order"); h.add(clip("")); check(h.clips.count == 3, "empty skipped"); h.maxBytes = 5; h.add(clip("too long")); check(h.clips.count == 3, "huge skipped")
check(!ClipHistory.shouldRecord(types: ["org.nspasteboard.ConcealedType"], allowConcealed: false) && ClipHistory.shouldRecord(types: ["org.nspasteboard.ConcealedType"], allowConcealed: true), "passwords")

let area = flipped(CGRect(x: 0, y: 70, width: 1512, height: 875), mainHeight: 982); check(area == CGRect(x: 0, y: 37, width: 1512, height: 875), "flip \(area)")
for q in Snap.allCases { let f = snapFrame(q, area: area); check(area.contains(f) && f.width > 400 && f.height > 400, "\(q)") }
check(snapFrame(.left, area: area).maxX == snapFrame(.right, area: area).minX && snapFrame(.leftthird, area: area).maxX == snapFrame(.righttwothirds, area: area).minX, "no gaps")
check(Snap.pick(0, horizontal: true) == nil && Snap.pick(1, horizontal: true) == .right && Snap.pick(-9, horizontal: true) == .leftthird && Snap.pick(1, horizontal: false) == .full, "pick")
let two = CGRect(x: 1512, y: 0, width: 1920, height: 1080); for q in Snap.allCases { check(two.contains(moved(snapFrame(q, area: area), from: area, to: two).insetBy(dx: 1, dy: 1)), "move \(q)") }
check(two.contains(moved(CGRect(x: -300, y: 900, width: 3000, height: 400), from: area, to: two)), "offscreen window comes back")
check(ddcSet(.brightness, 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A], "ddc \(ddcSet(.brightness, 50))"); check(ddcAsk(.brightness).last == 0xFD, "ddc ask")
let ans = ddcParse([0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B, 0], .brightness); check(ans?.now == 75 && ans?.max == 100 && ddcParse([0, 0], .volume) == nil && ddcParse([UInt8](repeating: 0, count: 12), .volume) == nil, "ddc answer")
print(fails == 0 ? "All \(n) checks passed" : "\(fails) of \(n) failed"); exit(fails == 0 ? 0 : 1)
