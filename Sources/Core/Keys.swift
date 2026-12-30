import Foundation

/// A key press written as text, for example "cmd+shift+]". Codes are for the ANSI layout.
struct KeyCombo: Equatable {
    var code: UInt16
    var cmd = false, shift = false, opt = false, ctrl = false, fn = false
    var isArrow: Bool { (123...126).contains(code) }

    static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53, "num+": 69, "num-": 78,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "home": 115, "pageup": 116, "fwddelete": 117, "end": 119,
        "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126]

    init?(_ text: String) {
        var s = text.lowercased().trimmingCharacters(in: .whitespaces)
        var k = KeyCombo(code: 0)
        let mods: [(String, WritableKeyPath<KeyCombo, Bool>)] =
            [("cmd+", \.cmd), ("shift+", \.shift), ("opt+", \.opt), ("ctrl+", \.ctrl), ("fn+", \.fn)]
        while let m = mods.first(where: { s.hasPrefix($0.0) }) { k[keyPath: m.1] = true; s.removeFirst(m.0.count) }
        guard let c = Self.codes[s] else { return nil }
        k.code = c
        self = k
    }
    private init(code: UInt16) { self.code = code }
}
