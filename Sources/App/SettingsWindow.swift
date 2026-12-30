import AppKit
import WebKit
import ServiceManagement
import UniformTypeIdentifiers

/// The settings screen is a local web page. The web view is only in memory while the window is open.
@MainActor
final class SettingsWindow: NSObject, WKScriptMessageHandler, NSWindowDelegate {
    private var window: NSWindow?
    private var web: WKWebView?
    private let controller: Controller
    private let save: (Config) -> Void
    private var lastSent = 0.0

    init(controller: Controller, save: @escaping (Config) -> Void) { self.controller = controller; self.save = save }

    /// Builds the window without showing it.
    func prepare() {
        if window == nil {
            let conf = WKWebViewConfiguration()
            conf.userContentController.add(self, name: "app")
            let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 1040, height: 700), configuration: conf)
            let w = NSWindow(contentRect: v.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Padwright"
            w.minSize = CGSize(width: 860, height: 600)
            w.isReleasedWhenClosed = false
            w.contentView = v
            w.delegate = self
            w.center()
            if let u = Bundle.main.url(forResource: "settings", withExtension: "html") {
                v.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent())
            }
            window = w; web = v
            controller.onDebug = { [weak self] in self?.live($0, $1, $2, $3) }
        }
    }
    func snapshot(_ done: @escaping (NSImage) -> Void) { web?.takeSnapshot(with: nil) { i, e in if let i { done(i) } else { print("snapshot: \(String(describing: e))") } } }

    func show() {
        prepare()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        controller.onDebug = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "app")
        web = nil; window = nil
    }

    private func live(_ t: [Touch], _ palms: Set<Int>, _ size: (w: Double, h: Double), _ event: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        guard event != nil || t.isEmpty || now - lastSent > 0.03 else { return }
        lastSent = now
        send("live", ["touches": t.map { [$0.x / size.w, $0.y / size.h, palms.contains($0.id) ? 1 : 0, $0.size] }, "w": size.w, "h": size.h, "event": event ?? ""])
    }

    private func send(_ name: String, _ value: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: value) else { return }
        web?.evaluateJavaScript("window.PW && PW.\(name)(\(String(decoding: d, as: UTF8.self)))", completionHandler: nil)
    }

    func sendState() {
        guard web != nil, let d = try? JSONEncoder().encode(controller.config), let c = try? JSONSerialization.jsonObject(with: d) else { return }
        send("load", ["config": c, "trusted": controller.hold.installed, "pads": controller.padCount, "login": SMAppService.mainApp.status == .enabled])
    }
    func sendStatus() { send("status", ["trusted": controller.hold.installed, "pads": controller.padCount]) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let op = m["op"] as? String else { return }
        switch op {
        case "ready": sendState()
        case "save":
            guard let o = m["config"], JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o),
                  let c = Config.read(d) else { return send("saved", ["ok": false]) }
            save(c)
            send("saved", ["ok": true])
        case "export":
            let p = NSSavePanel()
            p.nameFieldStringValue = "Padwright settings.json"
            p.allowedContentTypes = [.json]
            guard p.runModal() == .OK, let u = p.url else { return }
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            do { try e.encode(controller.config).write(to: u, options: .atomic); send("told", ["text": "Settings exported"]) }
            catch { send("told", ["text": "The file could not be saved there"]) }
        case "import":
            let p = NSOpenPanel()
            p.allowedContentTypes = [.json]
            guard p.runModal() == .OK, let u = p.url else { return }
            guard let d = try? Data(contentsOf: u), let c = Config.read(d) else { return send("told", ["text": "That file is not a Padwright settings file"]) }
            save(c); sendState(); send("told", ["text": "Settings imported"])
        case "reset": save(Config.standard); sendState()
        case "access":
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { _ = NSWorkspace.shared.open(u) }
        case "login":
            do {
                if m["on"] as? Bool == true { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { NSLog("Padwright login item: \(error)") }
            sendState()
        case "pickApp":
            let p = NSOpenPanel()
            p.directoryURL = URL(fileURLWithPath: "/Applications")
            p.allowedContentTypes = [.application]
            p.message = "Choose an app"
            guard p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier else { return }
            send("picked", ["bundle": id, "name": u.deletingPathExtension().lastPathComponent, "for": m["for"] as? String ?? ""])
        default: break
        }
    }
}
