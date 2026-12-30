import Foundation

// Pure logic: no Mac frameworks here, so it can be tested anywhere.
// All positions are millimetres on the trackpad, origin at the bottom left.

enum Edge: String, CaseIterable { case top, bottom, left, right
    var isHorizontal: Bool { self == .top || self == .bottom }
}
/// Double-tap areas: four corners and the middle of the top and bottom edges.
enum TapZone: String, CaseIterable { case tl, tr, bl, br, top, bottom }

struct Touch { var id: Int; var x: Double; var y: Double; var size = 8.0 }

enum GestureEvent: Equatable {
    case possible                    // a finger landed in a zone: remember the pointer position
    case slideBegan(Edge)
    case slideMoved(Edge, Double)    // mm since the last event, + is up or right
    case slideEnded(Edge)
    case slideCancelled(Edge)
    case swipe(Edge)
    case armed                       // a tap that may complete a gesture has landed: hold back its click
    case doubleTap(TapZone)
    case fingerTap(Int)              // three or four fingers together
    case tipTap(Bool)                // one finger resting, another tapped beside it: true is to the right
}

struct GestureEngine {
    // Physical size and tuning
    var width = 130.0, height = 80.0
    var band = 5.0                   // how close to the edge a slide must start
    var cornerSize = 12.0
    var sideArea = 1.0               // share of the side edges that responds, measured from the bottom
    var fineFactor = 0.35
    var palmSize = 18.0              // contacts larger than this are palms
    var slideStart = 4.0             // travel before a slide takes over
    var slideWindow = 0.8            // a finger that has rested longer than this is just resting
    var swipeTravel = 14.0, swipeTime = 0.35
    var tapTime = 0.25, tapMove = 2.5, doubleTapGap = 0.35

    // Zones that have an action. Anything not listed behaves as a normal trackpad.
    var slideEdges = Set<Edge>(), swipeEdges = Set<Edge>(), tapZones = Set<TapZone>(), fingerTaps = Set<Int>()
    var tipTaps = false

    private struct Contact { var x0, y0, t0, x, y: Double; var moved = 0.0; var palm = false }
    private struct Candidate { var id: Int; var edges: [Edge]; var zone: TapZone? }
    private enum Phase { case idle, candidate(Candidate), sliding(Edge, Int, Double, Set<Int>) }
    private var contacts: [Int: Contact] = [:]
    private var phase = Phase.idle
    private var lastTap: (zone: TapZone, time: Double)?
    private var group: (start: Double, most: Int, spoiled: Bool)?       // everything between all-up and all-up
    private var tip: (id: Int, anchor: Int)?

    var isSliding: Bool { if case .sliding = phase { return true }; return false }
    var palms: Set<Int> { Set(contacts.filter { $0.value.palm }.keys) }

    func length(of e: Edge) -> Double { e.isHorizontal ? width : height }
    private func depth(_ e: Edge, _ x: Double, _ y: Double) -> Double {
        switch e { case .left: return x; case .right: return width - x
                   case .bottom: return y; case .top: return height - y }
    }
    private func zone(_ x: Double, _ y: Double) -> TapZone? {
        let l = x <= cornerSize, r = x >= width - cornerSize, b = y <= cornerSize, t = y >= height - cornerSize
        if t && l { return .tl }; if t && r { return .tr }; if b && l { return .bl }; if b && r { return .br }
        if abs(x - width / 2) <= width / 6 { if height - y <= band * 1.5 { return .top }; if y <= band * 1.5 { return .bottom } }
        return nil
    }

    /// Abandon whatever is in progress (sleep, pause, trackpad unplugged).
    mutating func reset() -> [GestureEvent] {
        var out: [GestureEvent] = []
        if case .sliding(let e, _, _, _) = phase { out = [.slideCancelled(e)] }
        phase = .idle; lastTap = nil; tip = nil
        group?.spoiled = true
        return out
    }

    /// Feed every frame, with only the fingers that are really touching.
    /// `blocked` is true while typing, while a button is held, or when a required key is not held.
    mutating func feed(_ touches: [Touch], at now: Double, blocked: Bool = false, fine: Bool = false) -> [GestureEvent] {
        var out: [GestureEvent] = []
        let sliding: Int? = { if case .sliding(_, let id, _, _) = phase { return id }; return nil }()

        // 1. Update what we know about each finger
        let ids = Set(touches.map { $0.id })
        let lifted = contacts.filter { !ids.contains($0.key) }
        for k in lifted.keys { contacts[k] = nil }
        var fresh: [Int] = []
        for t in touches {
            if var c = contacts[t.id] {
                c.x = t.x; c.y = t.y
                c.moved = max(c.moved, hypot(t.x - c.x0, t.y - c.y0))
                if t.size > palmSize, t.id != sliding { c.palm = true }     // once a palm, always a palm
                contacts[t.id] = c
            } else {
                let c = Contact(x0: t.x, y0: t.y, t0: now, x: t.x, y: t.y, palm: t.size > palmSize)
                contacts[t.id] = c
                if !c.palm { fresh.append(t.id) }
            }
        }
        let live = contacts.filter { !$0.value.palm }
        func resting(_ c: Contact) -> Bool { now - c.t0 >= 0.25 && c.moved <= 2 }

        // 2. Three and four finger taps
        if !live.isEmpty || !contacts.isEmpty {
            if group == nil { group = (now, 0, false) }
            group!.most = max(group!.most, live.count)
            if blocked || contacts.count != live.count || contacts.values.contains(where: { $0.moved > 3 }) { group!.spoiled = true }
        } else if let g = group {
            group = nil
            if !g.spoiled, fingerTaps.contains(g.most), now - g.start <= 0.3 { out.append(.fingerTap(g.most)) }
        }

        // 3. One finger resting, another taps beside it
        if let t = tip {
            if let c = lifted[t.id] {
                if let a = contacts[t.anchor], a.moved <= 2.5, now - c.t0 <= 0.22, c.moved <= tapMove { out.append(.tipTap(c.x0 > a.x0)) }
                tip = nil
            } else if contacts[t.anchor] == nil || !fresh.isEmpty || blocked { tip = nil }
        } else if tipTaps, !blocked, fresh.count == 1, live.count == 2, let a = live.first(where: { $0.key != fresh[0] }), resting(a.value) {
            tip = (fresh[0], a.key)
            out.append(.armed)
        }

        // 4. Edges and corners
        switch phase {
        case .idle:
            guard fresh.count == 1, !blocked, let c = contacts[fresh[0]] else { if !fresh.isEmpty { lastTap = nil }; break }
            // A thumb resting on the pad is fine. Any other busy finger means this is an ordinary gesture.
            guard live.allSatisfy({ $0.key == fresh[0] || resting($0.value) }) else { lastTap = nil; break }
            let edges = Edge.allCases.filter {
                (slideEdges.contains($0) || swipeEdges.contains($0)) && depth($0, c.x, c.y) <= band
                    && ($0.isHorizontal || c.y <= height * sideArea) }
            let z = zone(c.x, c.y).flatMap { tapZones.contains($0) ? $0 : nil }
            if z == nil || lastTap?.zone != z || now - lastTap!.time > doubleTapGap { lastTap = nil }
            guard !edges.isEmpty || z != nil else { break }
            phase = .candidate(Candidate(id: fresh[0], edges: edges, zone: z))
            out.append(.possible)
            if lastTap != nil { out.append(.armed) }

        case .candidate(let c):
            if let f = lifted[c.id] {
                phase = .idle
                guard let z = c.zone, !blocked, now - f.t0 <= tapTime, f.moved <= tapMove else { lastTap = nil; break }
                if lastTap?.zone == z { lastTap = nil; out.append(.doubleTap(z)) } else { lastTap = (z, now) }
                break
            }
            guard !blocked, fresh.isEmpty, let f = contacts[c.id], !f.palm else { phase = .idle; lastTap = nil; break }
            let dx = f.x - f.x0, dy = f.y - f.y0
            for e in c.edges {
                let a = e.isHorizontal ? dx : dy, d = depth(e, f.x, f.y)
                let inward = d - depth(e, f.x0, f.y0)
                if slideEdges.contains(e), abs(a) >= slideStart, abs(a) > 1.5 * abs(inward), d <= band * 2 {
                    phase = .sliding(e, c.id, e.isHorizontal ? f.x : f.y, Set(contacts.keys)); lastTap = nil; tip = nil
                    out.append(.slideBegan(e))
                    return out
                }
                if swipeEdges.contains(e), inward >= swipeTravel, abs(a) < 0.6 * inward, now - f.t0 <= swipeTime {
                    phase = .idle; lastTap = nil
                    out.append(.swipe(e))
                    return out
                }
            }
            // Clearly an ordinary pointer movement, or a finger that is only resting: let go of it.
            if f.moved > swipeTravel * 1.5 || now - f.t0 > slideWindow { phase = .idle; lastTap = nil }

        case .sliding(let e, let id, let last, let before):
            guard let f = contacts[id] else { phase = .idle; out.append(.slideEnded(e)); break }
            let extra = live.keys.filter { !before.contains($0) }.count
            if extra >= 2 { phase = .idle; out.append(.slideCancelled(e)); break }
            let p = e.isHorizontal ? f.x : f.y, d = (p - last) * (extra == 1 || fine ? fineFactor : 1)
            phase = .sliding(e, id, p, before)
            if d != 0 { out.append(.slideMoved(e, d)) }
        }
        return out
    }
}

/// Turns continuous travel into whole steps, keeping the remainder.
struct Stepper {
    var size: Double
    private var rest = 0.0
    init(size: Double) { self.size = max(size, 0.5) }
    mutating func add(_ mm: Double) -> Int {
        rest += mm
        let n = (rest / size).rounded(.towardZero)
        rest -= n * size
        return Int(n)
    }
}

/// 0 to 180 minutes: single minutes up to 15, then five at a time.
func timerMinutes(fraction f: Double) -> Int {
    let s = Int(min(max(f / 0.8, 0), 1) * 48)
    return s <= 15 ? s : 15 + (s - 15) * 5
}
