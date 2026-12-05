import Foundation

// The Mac keys the phone has, beyond the ones an iPhone keyboard types: the modifier keys and how they're held,
// Escape beside them (in the trackpad's bottom edge and on the keyboard panel), Tab and the arrows under them on
// the panel, the keys the Commands page draws as a keyboard's (MacCommands.swift lists the rest of that page), and
// what typing becomes while a modifier is held. The names are the Mac Pro's (Sources/Keys.swift there);
// Tests/PhoneTests.swift puts every one of them through the Mac Pro's own reading, so the two apps can't drift
// apart. Nothing here needs an iPhone.

/// A modifier key, in the order a Mac's keyboard has them.
enum Modifier: String, CaseIterable {
    case control, option, command, shift

    /// As a Mac's menus mark it.
    var mark: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .command: return "⌘"
        case .shift: return "⇧"
        }
    }

    /// As it's read out.
    var spoken: String {
        return rawValue.capitalized
    }

    /// The word on its key, as a Mac's keyboard prints it. (Its SF Symbol has the same name.)
    var word: String {
        return rawValue
    }
}

/// The modifier keys, as the phone holds them. One tap holds a key for the next key struck or the next click
/// only; a second tap soon after holds it until it's tapped again.
struct Modifiers: Equatable {
    enum Hold { case off, once, held }

    /// How soon the second tap must come to hold the key, in seconds.
    static let quick = 0.4
    private var holds: [Modifier: Hold] = [:]
    private var tapped: [Modifier: Double] = [:]

    func hold(_ modifier: Modifier) -> Hold {
        return holds[modifier] ?? .off
    }

    /// [modifier] tapped at [now] (seconds, on any clock that only goes forward).
    mutating func tap(_ modifier: Modifier, at now: Double) {
        switch hold(modifier) {
        case .off: holds[modifier] = .once
        case .once: holds[modifier] = now - (tapped[modifier] ?? -Modifiers.quick) <= Modifiers.quick ? .held : .off
        case .held: holds[modifier] = .off
        }
        tapped[modifier] = now
    }

    /// Every modifier that goes with the next key, as the Mac Pro names them.
    var names: [String] {
        return Modifier.allCases.filter { hold($0) != .off }.map { $0.rawValue }
    }

    /// The ones held until tapped again.
    var held: [String] {
        return Modifier.allCases.filter { hold($0) == .held }.map { $0.rawValue }
    }

    /// What the Mac Pro is told to keep down: every one that's on. One that's down for the next key only is kept
    /// down there too, until that key or a click uses it up: a click isn't a key the phone sends its modifiers
    /// with, so it has to find them down already (Command, then a click on the trackpad).
    var kept: [String] {
        return names
    }

    var any: Bool {
        return !names.isEmpty
    }

    /// What the chip beside the status says of the keys that are down, as it's shown and as it's read out. "held"
    /// when every one of them stays down until it's tapped again; "down" when any is there for the next key or
    /// click only: that one won't stay, and "held" would say it does. nil when none is down.
    var said: (shown: String, spoken: String)? {
        let down = Modifier.allCases.filter { hold($0) != .off }
        guard !down.isEmpty else { return nil }
        let word = down.allSatisfy { hold($0) == .held } ? "held" : "down"
        return (shown: down.map { $0.mark }.joined() + " " + word,
                spoken: down.map { $0.spoken }.joined(separator: ", ") + " " + word + " on the Mac Pro")
    }

    /// A key was struck, or the trackpad clicked: the modifiers it goes with. Those down for one key only are
    /// let go.
    mutating func strike() -> [String] {
        let with = names
        for modifier in Modifier.allCases where hold(modifier) == .once { holds[modifier] = .off }
        return with
    }

    mutating func clear() {
        holds = [:]
        tapped = [:]
    }
}

/// A key drawn as a Mac's keyboard prints one: what the Mac Pro calls it, the symbol on it (an SF Symbol's name)
/// and the word under the symbol. An arrow has only its symbol, an F key only its word.
struct MacKey: Equatable, Identifiable {
    var name: String
    var symbol: String?
    var word: String?
    /// As it's read out, and what the Commands page's search finds it by.
    var spoken: String
    var id: String { name }
}

enum MacKeys {
    /// The keys in a row beside the modifiers: Escape and the four of them, and under those on the keyboard
    /// panel, Tab and the four arrows.
    static let across = 5
    /// The keys in a row where the Commands page draws them as a keyboard's.
    static let columns = 4

    /// Beside the modifiers, in the trackpad's bottom edge and on the keyboard panel.
    static let escape = MacKey(name: "escape", symbol: "escape", word: "esc", spoken: "Escape")
    static let tab = MacKey(name: "tab", symbol: "arrow.right.to.line", word: "tab", spoken: "Tab")

    /// The arrows, in the order a small keyboard's bottom row has them.
    static let arrows = [
        MacKey(name: "left", symbol: "arrow.left", word: nil, spoken: "Left"),
        MacKey(name: "up", symbol: "arrow.up", word: nil, spoken: "Up"),
        MacKey(name: "down", symbol: "arrow.down", word: nil, spoken: "Down"),
        MacKey(name: "right", symbol: "arrow.right", word: nil, spoken: "Right")]

    /// The keyboard panel's second row: what typing wants that an iPhone's keyboard hasn't (the next field, and
    /// the way through a list of what was found).
    static let typing = [tab] + arrows

    /// The Commands page's Keys, four to a row: what an iPhone's keyboard hasn't or has only to end its own
    /// typing, the four that page, then the arrows.
    static let board = [
        escape, tab,
        MacKey(name: "delete", symbol: "delete.backward", word: "delete", spoken: "Delete"),
        MacKey(name: "return", symbol: "return", word: "return", spoken: "Return"),
        MacKey(name: "home", symbol: "arrow.up.to.line", word: "home", spoken: "Home"),
        MacKey(name: "end", symbol: "arrow.down.to.line", word: "end", spoken: "End"),
        MacKey(name: "pageUp", symbol: "arrow.up.doc", word: "page up", spoken: "Page up"),
        MacKey(name: "pageDown", symbol: "arrow.down.doc", word: "page down", spoken: "Page down")] + arrows

    /// F1 to F12, under them.
    static let function = (1...12).map { MacKey(name: "f\($0)", symbol: nil, word: "F\($0)", spoken: "F\($0)") }

    /// Every key the phone has.
    static var all: [MacKey] {
        return board + function
    }

    /// The command that strikes [key] with [mods] (as the Mac Pro names them).
    static func command(_ key: MacKey, mods: [String]) -> [String: Any] {
        return mods.isEmpty ? ["op": "key", "key": key.name] : ["op": "key", "key": key.name, "mods": mods]
    }

    /// The key the Mac Pro calls [key], struck with [mods], as a Mac's menus write it: "⌥⌘⎋" (Control, Option,
    /// Shift, Command, then the key). A key with no mark of its own (a media key) is written by its modifiers
    /// alone.
    static func marks(_ key: String, _ mods: [Modifier]) -> String {
        let order: [Modifier] = [.control, .option, .shift, .command]
        let named = ["space": "Space", "tab": "⇥", "escape": "⎋", "return": "↩", "delete": "⌫", "forwardDelete": "⌦",
                     "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "↖", "end": "↘", "pageUp": "⇞",
                     "pageDown": "⇟"]
        let isFunction = key.hasPrefix("f") && Int(key.dropFirst()) != nil
        let own = named[key] ?? (key.count == 1 || isFunction ? key.uppercased() : "")
        return order.filter(mods.contains).map { $0.mark }.joined() + own
    }
}

/// What typing in the panel's field becomes, when it types where the Mac Pro's cursor is.
enum Strokes {
    /// The commands that make [old] into [new] there: what was taken off the end deleted, what was added typed.
    /// With [mods] held, each character added is that key struck with them (a shortcut), and nothing is typed.
    static func typed(from old: String, to new: String, mods: [String]) -> [[String: Any]] {
        let same = zip(old, new).prefix { $0 == $1 }.count
        let delete: [String: Any] = mods.isEmpty ? ["op": "key", "key": "delete"] : ["op": "key", "key": "delete", "mods": mods]
        var commands = Array(repeating: delete, count: old.count - same)
        let added = new.dropFirst(same)
        if mods.isEmpty {
            if !added.isEmpty { commands.append(["op": "type", "text": String(added)]) }
        } else {
            commands += added.map { ["op": "key", "key": String($0), "mods": mods] }
        }
        return commands
    }
}
