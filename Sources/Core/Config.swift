import Foundation

struct Action: Codable, Equatable {
    var kind: String
    var params: [String: String] = [:]
    static let none = Action(kind: "none")
}

/// Zone names: slide.top, swipe.left, tap.tr, tap.three, tap.tipl and so on. A zone missing from a profile falls back to Everywhere.
struct Profile: Codable, Equatable {
    var id: String
    var name: String
    var type: String        // "global", "app" or "site"
    var value: String       // bundle identifier or website
    var zones: [String: Action]
    var paused: Bool? = nil     // turn everything off in this app or site
}

struct Config: Codable, Equatable {
    var profiles: [Profile]
    var band = 5.0
    var cornerSize = 12.0
    var fineFactor = 0.35
    var haptic = 2              // 0 off, 1 light, 2 medium, 3 strong
    var hud = true
    var typingGuard = true
    var palmSize = 18.0
    var holdKey = ""            // "", fn, opt, ctrl or cmd
    var sideArea = 1.0
    var headphoneLimit = 1.0
    var ddc = true
    var hideIcon = false
    var paused = false
    var recordConcealed = false
    var clipLimit = 30

    func zones(bundleID: String?, host: String?) -> [String: Action] {
        var out = profiles.first { $0.type == "global" }?.zones ?? [:]
        if let b = bundleID, let p = profiles.first(where: { $0.type == "app" && $0.value == b }) {
            if p.paused == true { return [:] }
            out.merge(p.zones) { $1 }
        }
        if let h = host {
            let hits = profiles.filter { $0.type == "site" && !$0.value.isEmpty && (h == $0.value || h.hasSuffix("." + $0.value)) }
            if let p = hits.max(by: { $0.value.count < $1.value.count }) {
                if p.paused == true { return [:] }
                out.merge(p.zones) { $1 }
            }
        }
        return out.filter { $0.value.kind != "none" }
    }

    /// Reads a settings file from any version: missing entries get defaults and odd numbers are brought into range.
    static func read(_ data: Data) -> Config? {
        guard var o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["profiles"] != nil,
              let d = try? JSONEncoder().encode(standard), let base = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        for (k, v) in base where o[k] == nil { o[k] = v }
        guard let full = try? JSONSerialization.data(withJSONObject: o), var c = try? JSONDecoder().decode(Config.self, from: full) else { return nil }
        if !c.profiles.contains(where: { $0.type == "global" }) { c.profiles.insert(standard.profiles[0], at: 0) }
        c.band = min(max(c.band, 2), 10); c.cornerSize = min(max(c.cornerSize, 8), 20)
        c.fineFactor = min(max(c.fineFactor, 0.1), 1); c.palmSize = min(max(c.palmSize, 10), 40)
        c.sideArea = min(max(c.sideArea, 0.25), 1); c.headphoneLimit = min(max(c.headphoneLimit, 0.2), 1)
        c.clipLimit = min(max(c.clipLimit, 1), 100); c.haptic = min(max(c.haptic, 0), 3)
        return c
    }

    static func keys(_ back: String, _ fwd: String, step: String = "8", label: String) -> Action {
        Action(kind: "keys", params: ["back": back, "fwd": fwd, "step": step, "label": label])
    }
    static func press(_ k: String, _ label: String) -> Action { Action(kind: "press", params: ["keys": k, "label": label]) }

    static let standard: Config = {
        func app(_ n: String, _ id: String, _ z: [String: Action]) -> Profile { Profile(id: id, name: n, type: "app", value: id, zones: z) }
        func site(_ n: String, _ h: String, _ z: [String: Action]) -> Profile { Profile(id: h, name: n, type: "site", value: h, zones: z) }
        let zoom = Action(kind: "zoom"), seek = Action(kind: "seek")
        let tabs = Action(kind: "tabs")
        return Config(profiles: [
            Profile(id: "global", name: "Everywhere", type: "global", value: "", zones: [
                "slide.top": Action(kind: "clipboard"), "slide.left": Action(kind: "brightness"),
                "slide.right": Action(kind: "volume"), "slide.bottom": Action(kind: "apps"),
                "tap.tl": Action(kind: "playpause"), "tap.tr": Action(kind: "mute"),
                "tap.three": Action(kind: "middle")]),
            site("YouTube", "youtube.com", ["slide.bottom": seek, "tap.tl": press("k", "Play or pause"), "tap.tr": press("f", "Full screen")]),
            site("TradingView", "tradingview.com", ["slide.bottom": keys("left", "right", step: "3", label: "Move chart"),
                                                    "slide.left": keys("cmd+down", "cmd+up", label: "Zoom chart")]),
            app("Chrome", "com.google.Chrome", ["slide.bottom": tabs]),
            app("Safari", "com.apple.Safari", ["slide.bottom": tabs]),
            app("Excel", "com.microsoft.Excel", ["slide.bottom": keys("ctrl+pageup", "ctrl+pagedown", step: "12", label: "Sheets"),
                                                 "slide.left": keys("cmd+z", "cmd+y", step: "9", label: "Undo or redo")]),
            app("Word", "com.microsoft.Word", ["slide.left": keys("cmd+z", "cmd+y", step: "9", label: "Undo or redo")]),
            app("Edge", "com.microsoft.edgemac", ["slide.bottom": tabs]),
            app("Brave", "com.brave.Browser", ["slide.bottom": tabs]),
            app("Arc", "company.thebrowser.Browser", ["slide.bottom": tabs]),
            app("Firefox", "org.mozilla.firefox", ["slide.bottom": tabs]),
            app("Finder", "com.apple.finder", ["slide.bottom": tabs]),
            app("Terminal", "com.apple.Terminal", ["slide.bottom": tabs, "slide.left": zoom]),
            app("Music", "com.apple.Music", ["slide.bottom": Action(kind: "track")]),
            app("QuickTime Player", "com.apple.QuickTimePlayerX", ["slide.bottom": seek]),
            app("VLC", "org.videolan.vlc", ["slide.bottom": keys("cmd+opt+left", "cmd+opt+right", step: "5", label: "Position")]),
            app("PowerPoint", "com.microsoft.Powerpoint", ["slide.bottom": keys("pageup", "pagedown", step: "10", label: "Slides")]),
            app("Preview", "com.apple.Preview", ["slide.left": zoom]),
            app("VS Code", "com.microsoft.VSCode", ["slide.bottom": keys("cmd+shift+[", "cmd+shift+]", step: "12", label: "Editors"), "slide.left": zoom]),
            app("Photoshop", "com.adobe.Photoshop", ["slide.bottom": keys("[", "]", step: "5", label: "Brush size"), "slide.left": zoom]),
            app("Figma", "com.figma.Desktop", ["slide.left": zoom]),
            app("Final Cut Pro", "com.apple.FinalCut", ["slide.bottom": keys("left", "right", step: "3", label: "Frames"), "slide.left": zoom]),
            app("Blender", "org.blenderfoundation.blender", ["slide.bottom": keys("left", "right", step: "3", label: "Frames"),
                                                             "slide.left": keys("num-", "num+", label: "Zoom")]),
            app("Spotify", "com.spotify.client", ["slide.bottom": Action(kind: "track")]),
        ])
    }()
}
