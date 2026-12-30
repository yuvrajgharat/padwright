import AppKit

@MainActor
final class Clipboard {
    var history = ClipHistory()
    var allowConcealed = false
    var enabled = true
    private var seen = NSPasteboard.general.changeCount
    private var timer: Timer?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func check() {
        let pb = NSPasteboard.general
        guard pb.changeCount != seen else { return }
        seen = pb.changeCount
        guard enabled, let items = pb.pasteboardItems, !items.isEmpty else { return }
        let types = Set((pb.types ?? []).map { $0.rawValue })
        guard ClipHistory.shouldRecord(types: types, allowConcealed: allowConcealed) else { return }
        let data = items.map { item in
            var d: [String: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t.rawValue] = v } }
            return d
        }
        let image = types.contains("public.png") || types.contains("public.tiff")
        history.add(Clip(items: data, text: pb.string(forType: .string), isImage: image,
                         source: NSWorkspace.shared.frontmostApplication?.localizedName))
    }

    /// Pastes the current text without its formatting, then puts the original back.
    func pastePlain() -> Bool {
        check()
        let pb = NSPasteboard.general
        guard let t = pb.string(forType: .string), !t.isEmpty else { return false }
        let original = history.clips.first.flatMap { $0.text == t ? $0 : nil }
        pb.clearContents()
        pb.setString(t, forType: .string)
        seen = pb.changeCount
        let mine = seen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Keyboard.press("cmd+v") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let original, pb.changeCount == mine else { return }
            self.write(original)
        }
        return true
    }

    private func write(_ c: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(c.items.map { d in
            let i = NSPasteboardItem()
            for (t, v) in d { i.setData(v, forType: NSPasteboard.PasteboardType(t)) }
            return i
        })
        seen = pb.changeCount
    }

    func paste(_ c: Clip) {
        write(c)
        history.add(c)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Keyboard.press("cmd+v") }
    }
}
