import Foundation

/// The phone's commands for the pointer and the keys, as the lines the helper takes (control/control.c), and what
/// the helper says back. Also the same for the helper before it (Woodruff Watch Pointer, which a Mac Pro keeps
/// until this build's has been given its permission, see ControlLink.swift): it knows no modifier keys, no media
/// keys, and only the left and right buttons.
///
/// A command is the phone's JSON, read into a dictionary: {"op": "move", "dx": 3, "dy": -1}, {"op": "click",
/// "right": true, "count": 2}, {"op": "press"/"release", "button": 0}, {"op": "scroll", ...}, {"op": "key",
/// "key": "c", "mods": ["command"]}, {"op": "type", "text": "hello"}, {"op": "mods", "mods": ["shift"]} (held
/// until changed), {"op": "hold"} (the phone saying it still holds something).
///
/// Nothing here needs a Mac: Tests/CommandsTests.swift runs anywhere.
enum Commands {
    /// The text box with the focus on the Mac, as the helper saw it.
    struct Field: Equatable {
        var label: String
        var text: String
        var secure: Bool
    }

    /// What the helper says of itself: whether it has macOS's Accessibility permission, and the focused box.
    struct State: Equatable {
        var trusted: Bool
        var box: Field?
    }

    /// The buttons and modifier keys the phone's commands have left held, so they can be let go if the phone
    /// goes away holding them.
    struct Held {
        private var buttons = 0
        private var mods = false
        var any: Bool { return buttons != 0 || mods }

        mutating func note(_ c: [String: Any]) {
            switch c["op"] as? String ?? "" {
            case "press": buttons |= 1 << button(c)
            case "release": buttons &= ~(1 << button(c))
            case "mods": mods = Keys.flags(c["mods"]) != 0
            default: break
            }
        }

        mutating func clear() {
            buttons = 0
            mods = false
        }
    }

    /// The keys that are Woodruff Watch's own to carry out, not the helper's: what plays and how loud are its
    /// business while it shows a film, and two keys open a part of macOS.
    static let own: Set<String> = ["playPause", "volumeUp", "volumeDown", "mute", "missionControl", "launchpad"]

    /// Whether [c] is the helper's alone, so it can go straight to it from whatever thread it arrived on.
    static func direct(_ c: [String: Any]) -> Bool {
        switch c["op"] as? String ?? "" {
        case "move", "scroll", "click", "press", "release", "type", "mods", "hold": return true
        case "key": return !own.contains(c["key"] as? String ?? "")
        default: return false
        }
    }

    /// A key that would take the phone's way to this Mac with it. The phone is this Mac's only keyboard and mouse:
    /// with Woodruff Watch gone, nothing is left to open it again with.
    enum Ending: Equatable {
        /// Command-Q, which quits the app in front.
        case quit
        /// Command-W, which closes the window in front (Woodruff Watch quits when its own is closed).
        case close
        /// Shift-Command-Q, with Option or without: logs out, and every app with it.
        case logOut
    }

    /// What [c] would end, were it struck; nil for every other command.
    static func ending(_ c: [String: Any]) -> Ending? {
        guard c["op"] as? String == "key", let name = c["key"] as? String, name.count == 1 else { return nil }
        let flags = with(name, Keys.flags(c["mods"]))
        // (Control-Command-Q locks the screen, which the phone can undo.)
        guard flags & Keys.command != 0, flags & Keys.control == 0 else { return nil }
        switch name.lowercased() {
        case "q": return flags & Keys.shift != 0 ? .logOut : .quit
        case "w": return .close
        default: return nil
        }
    }

    /// Whether [c] is the phone touching the pointer or a key, which lights a display gone dark (as a mouse or a
    /// keyboard would). Not its word each second that something is still held: the display would never sleep.
    static func stirs(_ c: [String: Any]) -> Bool {
        return ["move", "scroll", "click", "press", "key", "type"].contains(c["op"] as? String ?? "")
    }

    /// The helper's lines for [c]; none when it isn't the helper's to do, or names a key there isn't.
    static func lines(_ c: [String: Any]) -> [String] {
        switch c["op"] as? String ?? "" {
        case "move": return ["move \(text(number(c["dx"]))) \(text(number(c["dy"])))"]
        case "scroll": return ["scroll \(text(number(c["dx"]))) \(text(number(c["dy"])))"]
        case "click": return ["click \(button(c)) \(count(c))"]
        case "press": return ["press \(button(c)) 1"]
        case "release": return ["press \(button(c)) 0"]
        case "mods": return ["mods " + String(Keys.flags(c["mods"]), radix: 16)]
        case "type": return typing(c["text"] as? String ?? "")
        case "key": return key(c["key"] as? String ?? "", Keys.flags(c["mods"]))
        default: return []
        }
    }

    /// The same for the helper before this one: nil when it can't do what's asked.
    static func old(_ c: [String: Any]) -> [String]? {
        switch c["op"] as? String ?? "" {
        case "move": return lines(c)
        case "scroll": return ["scroll \(text(number(c["dx"]).rounded())) \(text(number(c["dy"]).rounded()))"]
        case "click": return button(c) < 2 ? ["click \(button(c)) \(count(c))"] : nil
        case "press": return button(c) == 0 ? ["press 1"] : nil
        case "release": return button(c) == 0 ? ["press 0"] : nil
        case "hold": return []
        case "type":
            let typed = c["text"] as? String ?? ""
            return typed.isEmpty ? [] : ["type " + hex(typed)]
        case "key":
            let name = c["key"] as? String ?? ""
            if Keys.aux(name) != nil || with(name, Keys.flags(c["mods"])) != 0 { return nil }
            return Keys.code(name).map { ["key \($0)"] } ?? []
        default: return nil
        }
    }

    /// Which helper carries [c] out, and with what lines. This build's whenever it has the permission, and when
    /// neither has (macOS may let it through all the same); the one before only while it alone has the
    /// permission, and then only for what it can do.
    static func route(_ c: [String: Any], trusted: Bool, old oldTrusted: Bool) -> (old: Bool, lines: [String]) {
        if !trusted, oldTrusted, let known = old(c) { return (true, known) }
        return (false, lines(c))
    }

    /// The lines that unlock the Mac with [password]: whatever is in the box cleared (Command-Delete, which is
    /// harmless where it does nothing), the password typed, Return. None for no password.
    static func unlock(_ password: String) -> [String] {
        return password.isEmpty ? [] : ["key 51 100000"] + typing(password) + ["key 36 0"]
    }

    /// The same for the helper before this one, which can't clear the box first.
    static func oldUnlock(_ password: String) -> [String] {
        return password.isEmpty ? [] : ["type " + hex(password), "key 36"]
    }

    /// What the helper answers to "state": "1 none", or "1 HEX(label) HEX(text) SECURE". nil for anything else.
    static func state(_ line: String) -> State? {
        let words = line.split(separator: " ").map(String.init)
        guard let first = words.first, first == "0" || first == "1" else { return nil }
        if words.count == 2, words[1] == "none" { return State(trusted: first == "1", box: nil) }
        guard words.count == 4, words[3] == "0" || words[3] == "1" else { return nil }
        return State(trusted: first == "1", box: Field(label: unhex(words[1]), text: unhex(words[2]), secure: words[3] == "1"))
    }

    /// [text] as the helpers take it: its UTF-8 written as hex.
    static func hex(_ text: String) -> String {
        return text.utf8.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }

    /// The text written as hex in [hex], up to the first thing that isn't a pair of hex digits; "-" is no text.
    static func unhex(_ hex: String) -> String {
        var bytes = [UInt8]()
        var rest = Substring(hex)
        while rest.count >= 2, let byte = UInt8(rest.prefix(2), radix: 16) {
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: The parts

    /// Each character of [text] as a key struck: the key an American keyboard types it with (and Shift, when it
    /// takes it) together with the character itself, which is what arrives whatever the Mac's layout says that
    /// key is. A character no key types goes with the A key.
    private static func typing(_ text: String) -> [String] {
        return text.map { character -> String in
            if character == "\n" || character == "\r" || character == "\r\n" { return "key 36 0" }
            if character == "\t" { return "key 48 0" }
            let typed = hex(String(character))
            guard let strike = Keys.strike(character) else { return "key 0 0 \(typed)" }
            return "key \(strike.code) \(strike.shift ? "20000" : "0") \(typed)"
        }
    }

    /// The modifiers [name] is struck with: [flags], and Shift when [name] is a character that takes it ("?").
    private static func with(_ name: String, _ flags: UInt) -> UInt {
        let shifted = name.count == 1 && Keys.strike(Character(name))?.shift == true
        return flags | (shifted ? Keys.shift : 0)
    }

    private static func key(_ name: String, _ flags: UInt) -> [String] {
        if let aux = Keys.aux(name) { return ["aux \(aux)"] }
        guard let code = Keys.code(name) else { return [] }
        return ["key \(code) " + String(with(name, flags) | Keys.marks(code), radix: 16)]
    }

    /// A number from the phone's JSON; 0 for what isn't one, or is beyond any pixel.
    private static func number(_ value: Any?) -> Double {
        var d = 0.0
        if let v = value as? Double { d = v } else if let v = value as? Int { d = Double(v) } else if let v = value as? NSNumber, !(value is Bool) { d = v.doubleValue }
        return d.isFinite && abs(d) <= 1e9 ? d : 0
    }

    /// A whole number from the phone's JSON, kept within [low] and [high] (and so never beyond what an Int holds).
    private static func whole(_ value: Any?, _ low: Int, _ high: Int) -> Int {
        var d = 0.0
        if let v = value as? Double { d = v } else if let v = value as? Int { d = Double(v) } else if let v = value as? NSNumber, !(value is Bool) { d = v.doubleValue }
        if d.isNaN { return low }
        return Int(max(Double(low), min(Double(high), d)))
    }

    /// The mouse button [c] means: 0 left, 1 right ("right": true, as the phone has always said it), 2 middle.
    private static func button(_ c: [String: Any]) -> Int {
        return c["right"] as? Bool == true ? 1 : whole(c["button"], 0, 2)
    }

    private static func count(_ c: [String: Any]) -> Int {
        return whole(c["count"], 1, 3)
    }

    /// A number as the helpers read it: whole when it is, else to a thousandth.
    private static func text(_ d: Double) -> String {
        return d == d.rounded() ? String(Int(d)) : String(format: "%.3f", d)
    }
}
