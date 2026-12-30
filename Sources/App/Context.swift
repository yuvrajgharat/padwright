import AppKit

/// Knows the front app, the website in a browser, and the order apps were last used.
@MainActor
final class Context {
    private(set) var bundleID: String?
    private(set) var host: String?
    private(set) var recent: [NSRunningApplication] = []
    var needsSites = false
    var onChange: (() -> Void)?
    private var timer: Timer?
    private var asking = false

    // Firefox and other browsers that can't be asked for their address still get app profiles.
    private let scripts: [String: String] = {
        var d = ["com.apple.Safari": "tell application id \"com.apple.Safari\" to get URL of front document"]
        for b in ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser"] {
            d[b] = "tell application id \"\(b)\" to get URL of active tab of front window"
        }
        return d
    }()

    func start() {
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontChanged() }
        }
        recent = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        frontChanged()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.askBrowser() }
        }
    }

    private func frontChanged() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        recent.removeAll { $0.processIdentifier == app.processIdentifier || $0.isTerminated }
        if app.activationPolicy == .regular { recent.insert(app, at: 0) }
        bundleID = app.bundleIdentifier
        host = nil
        onChange?()
        askBrowser()
    }

    func switchable() -> [NSRunningApplication] {
        recent.removeAll { $0.isTerminated }
        let known = Set(recent.map { $0.processIdentifier })
        recent += NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !known.contains($0.processIdentifier) }
        return recent
    }

    private func askBrowser() {
        guard needsSites, !asking, let id = bundleID, let script = scripts[id] else { return }
        asking = true
        DispatchQueue.global(qos: .utility).async {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var h: String?
            if (try? p.run()) != nil {
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                h = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
            }
            let found = h
            DispatchQueue.main.async {
                self.asking = false
                guard self.bundleID == id, self.host != found else { return }
                self.host = found
                self.onChange?()
            }
        }
    }
}
