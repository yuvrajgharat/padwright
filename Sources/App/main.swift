import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Padwright/config.json")
    private var controller: Controller!
    private var settings: SettingsWindow!
    private var item: NSStatusItem!
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = Controller(config: load())
        settings = SettingsWindow(controller: controller) { [weak self] in self?.store($0) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.inset.filled", accessibilityDescription: "Padwright")
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        installEditMenu()
        controller.onTimerText = { [weak self] t in self?.item.button?.title = t.map { " " + $0 } ?? "" }
        item.button?.appearsDisabled = controller.config.paused
        controller.onPause = { [weak self] in self?.togglePause() }
        item.isVisible = !controller.config.hideIcon
        controller.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart(after: 2) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.cancelAll() }
        }

        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if !controller.hold.install() {
            settings.show()
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, AXIsProcessTrusted(), self.controller.hold.install() else { return }
                    self.permissionTimer?.invalidate()
                    self.settings.sendStatus()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { controller.cancelAll() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { settings.show(); return true }

    private func restart(after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { self.controller.restartPads(); self.settings.sendStatus() }
    }

    // MARK: Settings file

    private func load() -> Config {
        guard let d = try? Data(contentsOf: file) else { return .standard }
        if let c = Config.read(d) { return c }
        // Unreadable: keep a copy rather than lose it, then start from the defaults.
        try? d.write(to: file.appendingPathExtension("unreadable"))
        return .standard
    }
    private func store(_ c: Config) {
        controller.config = c
        item?.isVisible = !c.hideIcon
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(c).write(to: file, options: .atomic)
        } catch { NSLog("Padwright could not save settings: \(error)") }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ s: Selector, _ k: String = "") { menu.addItem(withTitle: t, action: s, keyEquivalent: k).target = self }
        if !controller.hold.installed { add("Allow Accessibility access…", #selector(openSettings)); menu.addItem(.separator()) }
        add(controller.config.paused ? "Resume" : "Pause", #selector(togglePause))
        if controller.isTiming { add("Cancel timer", #selector(cancelTimer)) }
        add("Clear clipboard history", #selector(clearClips))
        add("Reconnect trackpad", #selector(reconnect))
        menu.addItem(.separator())
        add("Settings…", #selector(openSettings), ",")
        add("Quit Padwright", #selector(quit), "q")
    }
    @objc private func openSettings() { settings.show() }
    @objc private func togglePause() {
        controller.cancelAll()
        var c = controller.config; c.paused.toggle(); store(c)
        item.button?.appearsDisabled = c.paused
        settings.sendState()
    }
    @objc private func cancelTimer() { controller.stopTimer() }
    @objc private func clearClips() { controller.clipboard.history.clear() }
    @objc private func reconnect() { restart(after: 0) }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Without an Edit menu, copy and paste would not work in the settings text boxes.
    private func installEditMenu() {
        let main = NSMenu(), holder = NSMenuItem(), edit = NSMenu(title: "Edit")
        for (t, s, k) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: t, action: NSSelectorFromString(s), keyEquivalent: k)
        }
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }
}

// `Padwright --diagnose` prints what this Mac supports, for troubleshooting.
@MainActor
func diagnose() {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    print("macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
    let pads = Multitouch()
    print("Trackpads found: \(pads.start())")
    for s in pads.sizes.values { print("  size \(s.w) x \(s.h) mm") }
    pads.stop()
    print("Volume: \(Audio.get(input: false).map { "\(Int($0 * 100))%" } ?? "not adjustable on this output")")
    print("Microphone: \(Audio.get(input: true).map { "\(Int($0 * 100))%" } ?? "not adjustable")")
    print("Brightness: \(Int(Brightness.get(CGMainDisplayID()) * 100))%")
    print("Keyboard light: \(KeyLight.get().map { "\(Int($0 * 100))%" } ?? "not found")")
}

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--diagnose") { diagnose(); exit(0) }
    let app = NSApplication.shared
    if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
        app.setActivationPolicy(.prohibited)
        SelfTest.run(CommandLine.arguments[i + 1])
        app.run()
    }
    let delegate = AppDelegate()
    app.delegate = delegate            // held weakly, so keep it alive until the app ends
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
