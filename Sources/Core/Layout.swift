import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Window positions as shares of the screen, origin at the top left.
enum Snap: String, CaseIterable {
    case left, right, top, bottom, full, center, leftthird, rightthird, lefttwothirds, righttwothirds, tl, tr, bl, br

    var unit: CGRect {
        let t = 1.0 / 3
        switch self {
        case .left: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .right: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .top: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottom: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .full: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center: return CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.8)
        case .leftthird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .rightthird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .lefttwothirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .righttwothirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .tl: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .tr: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bl: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .br: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        }
    }
    var title: String {
        switch self {
        case .left: return "Left half"; case .right: return "Right half"; case .top: return "Top half"; case .bottom: return "Bottom half"
        case .full: return "Fill screen"; case .center: return "Center"; case .leftthird: return "Left third"; case .rightthird: return "Right third"
        case .lefttwothirds: return "Left two thirds"; case .righttwothirds: return "Right two thirds"
        case .tl: return "Top left"; case .tr: return "Top right"; case .bl: return "Bottom left"; case .br: return "Bottom right"
        }
    }
    /// What a slide picks: the further you go, the further down the list. Back to the start picks nothing.
    static func pick(_ step: Int, horizontal: Bool) -> Snap? {
        let up: [Snap] = horizontal ? [.right, .righttwothirds, .rightthird] : [.full, .top, .tr]
        let down: [Snap] = horizontal ? [.left, .lefttwothirds, .leftthird] : [.center, .bottom, .br]
        if step == 0 { return nil }
        let l = step > 0 ? up : down
        return l[min(abs(step), l.count) - 1]
    }
}

/// AppKit measures from the bottom of the main screen, windows from its top.
func flipped(_ r: CGRect, mainHeight: Double) -> CGRect { CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height) }

func snapFrame(_ s: Snap, area: CGRect) -> CGRect {
    let u = s.unit
    let x0 = (area.minX + u.minX * area.width).rounded(), x1 = (area.minX + u.maxX * area.width).rounded()
    let y0 = (area.minY + u.minY * area.height).rounded(), y1 = (area.minY + u.maxY * area.height).rounded()
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

/// Same relative place and size on another screen, always fully inside it.
func moved(_ w: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
    let k = CGSize(width: min(w.width / max(a.width, 1), 1) * b.width, height: min(w.height / max(a.height, 1), 1) * b.height)
    let x = b.minX + (w.minX - a.minX) / max(a.width, 1) * b.width, y = b.minY + (w.minY - a.minY) / max(a.height, 1) * b.height
    return CGRect(x: min(max(x, b.minX), b.maxX - k.width).rounded(), y: min(max(y, b.minY), b.maxY - k.height).rounded(),
                  width: k.width.rounded(), height: k.height.rounded())
}

/// Commands to a monitor over its cable (DDC/CI). The last byte is a checksum over the address and data.
enum MonitorControl: UInt8 { case brightness = 0x10, volume = 0x62 }
func ddcSet(_ c: MonitorControl, _ v: UInt16) -> [UInt8] {
    let d: [UInt8] = [0x84, 0x03, c.rawValue, UInt8(v >> 8), UInt8(v & 0xFF)]
    return d + [d.reduce(0x6E ^ 0x51) { $0 ^ $1 }]
}
/// Questions leave 0x51 out of the checksum.
func ddcAsk(_ c: MonitorControl) -> [UInt8] { let d: [UInt8] = [0x82, 0x01, c.rawValue]; return d + [d.reduce(0x6E) { $0 ^ $1 }] }
/// Reply layout: 0x02 at 2, no error at 3, the control at 4, highest value at 6 and 7, current at 8 and 9.
func ddcParse(_ b: [UInt8], _ c: MonitorControl) -> (now: Int, max: Int)? {
    guard b.count >= 10, b[2] == 0x02, b[3] == 0, b[4] == c.rawValue else { return nil }
    let m = Int(b[6]) << 8 | Int(b[7]), v = Int(b[8]) << 8 | Int(b[9])
    return m > 0 && v <= m ? (v, m) : nil
}
