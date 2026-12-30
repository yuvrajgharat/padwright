import AppKit

enum HUDContent {
    case level(symbol: String, title: String, value: Double)
    case note(symbol: String, title: String, detail: String)
    case clips([Clip], Int)
    case window(Snap?)
    case apps([NSRunningApplication], Int)
}

/// The floating display. It never takes focus and never receives clicks.
@MainActor
final class HUD {
    private let view = HUDView(frame: .zero)
    private let panel: NSPanel
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = view
    }

    func show(_ c: HUDContent, edge: Edge?, hideAfter: Double? = nil) {
        hideWork?.cancel()
        view.content = c
        let size = Self.size(c)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        var o = CGPoint(x: f.midX - size.width / 2, y: f.minY + 48)
        switch edge {
        case .left?: o = CGPoint(x: f.minX + 24, y: f.midY - size.height / 2)
        case .right?: o = CGPoint(x: f.maxX - size.width - 24, y: f.midY - size.height / 2)
        case .top?: o.y = f.maxY - size.height - 24
        default: break
        }
        panel.setFrame(CGRect(origin: o, size: size), display: true)
        view.needsDisplay = true
        panel.orderFrontRegardless()
        if let s = hideAfter { hide(after: s) }
    }

    static func size(_ c: HUDContent) -> CGSize {
        switch c {
        case .level, .note: return CGSize(width: 270, height: 74)
        case .clips: return CGSize(width: 740, height: 190)
        case .window: return CGSize(width: 270, height: 190)
        case .apps: return CGSize(width: 520, height: 140)
        }
    }

    func hide(after s: Double = 0.5) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.panel.orderOut(nil) } }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
}

@MainActor
final class HUDView: NSView {
    var content: HUDContent?
    private let accent = NSColor(red: 1, green: 0.48, blue: 0.27, alpha: 1)

    private func text(_ s: String, _ r: CGRect, size: CGFloat = 13, bold: Bool = false, dim: Bool = false, center: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = r.height > size * 2 ? .byWordWrapping : .byTruncatingTail
        p.alignment = center ? .center : .left
        NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(dim ? 0.62 : 1), .paragraphStyle: p]).draw(in: r)
    }
    private func symbol(_ name: String, _ r: CGRect) {
        let conf = NSImage.SymbolConfiguration(pointSize: 20, weight: .medium).applying(.init(paletteColors: [.white]))
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { return }
        i.draw(in: CGRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height))
    }
    private func fill(_ r: CGRect, _ radius: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }

    override func draw(_ dirtyRect: CGRect) {
        fill(bounds, 20, NSColor(white: 0.09, alpha: 0.94))
        let w = bounds.width, h = bounds.height
        switch content {
        case .level(let sym, let title, let v)?:
            symbol(sym, CGRect(x: 16, y: 0, width: 32, height: h))
            text(title, CGRect(x: 62, y: 40, width: w - 130, height: 18), bold: true)
            text("\(Int((v * 100).rounded()))%", CGRect(x: w - 62, y: 40, width: 46, height: 18), dim: true)
            fill(CGRect(x: 62, y: 20, width: w - 82, height: 8), 4, NSColor.white.withAlphaComponent(0.18))
            if v > 0 { fill(CGRect(x: 62, y: 20, width: max((w - 82) * v, 8), height: 8), 4, accent) }
        case .note(let sym, let title, let detail)?:
            symbol(sym, CGRect(x: 16, y: 0, width: 32, height: h))
            text(title, CGRect(x: 62, y: 38, width: w - 78, height: 18), bold: true)
            text(detail, CGRect(x: 62, y: 18, width: w - 78, height: 17), size: 12, dim: true)
        case .clips(let clips, let sel)?:
            text(sel < 0 ? "Slide right to choose a copy" : "Lift to paste  ·  \(sel + 1) of \(clips.count)",
                 CGRect(x: 20, y: h - 30, width: w - 40, height: 17), size: 12, dim: true)
            let cw: CGFloat = 170, gap: CGFloat = 10, first = min(max(sel - 1, 0), max(clips.count - 4, 0))
            for (n, i) in (first..<min(first + 4, clips.count)).enumerated() {
                let r = CGRect(x: 15 + CGFloat(n) * (cw + gap), y: 16, width: cw, height: h - 56)
                fill(r, 12, i == sel ? accent : NSColor.white.withAlphaComponent(0.12))
                let inner = r.insetBy(dx: 11, dy: 10)
                let body = CGRect(x: inner.minX, y: inner.minY + 18, width: inner.width, height: inner.height - 18)
                let c = clips[i]
                if c.isImage, let d = c.items.first?["public.png"] ?? c.items.first?["public.tiff"], let img = NSImage(data: d), img.size.width > 0, img.size.height > 0 {
                    let k = min(body.width / img.size.width, body.height / img.size.height)
                    img.draw(in: CGRect(x: body.minX, y: body.maxY - img.size.height * k, width: img.size.width * k, height: img.size.height * k))
                } else {
                    text(String((c.text ?? "File or other content").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)), body, size: 12)
                }
                text(c.source ?? "", CGRect(x: inner.minX, y: inner.minY - 2, width: inner.width, height: 14), size: 10, dim: i != sel)
            }
        case .window(let snap)?:
            let r = CGRect(x: 39, y: 48, width: 192, height: 120)
            fill(r, 10, NSColor.white.withAlphaComponent(0.14))
            if let u = snap?.unit {
                fill(CGRect(x: r.minX + u.minX * r.width, y: r.maxY - u.maxY * r.height, width: u.width * r.width, height: u.height * r.height).insetBy(dx: 3, dy: 3), 7, accent)
            }
            text(snap?.title ?? "Slide to choose", CGRect(x: 20, y: 18, width: w - 40, height: 18), bold: true, center: true)
        case .apps(let apps, let sel)?:
            let iw: CGFloat = 80, first = min(max(sel - 2, 0), max(apps.count - 6, 0))
            for (n, i) in (first..<min(first + 6, apps.count)).enumerated() {
                let r = CGRect(x: 20 + CGFloat(n) * iw, y: 46, width: iw, height: iw)
                if i == sel { fill(r, 16, accent) }
                apps[i].icon?.draw(in: r.insetBy(dx: 11, dy: 11))
            }
            text(apps.indices.contains(sel) ? apps[sel].localizedName ?? "" : "", CGRect(x: 20, y: 18, width: w - 40, height: 18), bold: true, center: true)
        case nil: break
        }
    }
}
