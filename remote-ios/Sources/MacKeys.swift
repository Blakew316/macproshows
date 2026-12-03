import Foundation

// The Mac keys the phone's keyboard panel has, beyond the ones an iPhone keyboard types: the modifier keys and
// how they're held, the pages of keys under them (the keys an iPhone's keyboard hasn't, the shortcuts, the media
// keys, F1 to F12), and what typing becomes while a modifier is held. A page is rows of at most four keys, each
// with its word on it, so the panel shows all of a page at once and nothing has to be guessed at or scrolled to
// (MacKeyRows.swift draws them). The names are the Mac Pro's (Sources/Keys.swift there); Tests/PhoneTests.swift
// puts every one of them through the Mac Pro's own reading, so the two apps can't drift apart. Nothing here needs
// an iPhone.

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

/// The modifier keys, as the phone holds them. One tap holds a key for the next key struck only; a second tap
/// soon after holds it until it's tapped again (the Mac Pro is told to keep it down: `held`).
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

    /// The ones held until tapped again: what the Mac Pro keeps down.
    var held: [String] {
        return Modifier.allCases.filter { hold($0) == .held }.map { $0.rawValue }
    }

    var any: Bool {
        return !names.isEmpty
    }

    /// A key was struck: the modifiers it goes with. Those held for one key only are let go.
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

/// A page of the panel's Mac keys: its tab puts its keys under the modifiers.
enum KeyPage: String, CaseIterable, Identifiable {
    case keys, shortcuts, media, function

    var id: String { rawValue }

    /// As its tab reads.
    var title: String {
        switch self {
        case .keys: return "Keys"
        case .shortcuts: return "Shortcuts"
        case .media: return "Media"
        case .function: return "F1–F12"
        }
    }
}

/// A key on the panel's pages: what the Mac Pro calls it, the symbol on it (an SF Symbol's name) and the word under
/// the symbol, as a Mac's keyboard prints both. An arrow has only its symbol, an F key only its word.
struct MacKey: Equatable, Identifiable {
    var name: String
    var symbol: String?
    var word: String?
    /// As it's read out.
    var spoken: String
    var id: String { name }
}

/// A shortcut on the panel: what it does, the key and the modifiers that do it.
struct Shortcut: Identifiable {
    var title: String
    var key: String
    var mods: [Modifier]
    var id: String { title }

    /// As a Mac's menus write it: "⌥⌘Esc" (Control, Option, Shift, Command, then the key).
    var marks: String {
        let order: [Modifier] = [.control, .option, .shift, .command]
        let names = ["space": "Space", "tab": "⇥", "escape": "Esc", "return": "↩", "delete": "⌫"]
        return order.filter(mods.contains).map { $0.mark }.joined() + (names[key] ?? key.uppercased())
    }

    /// The command that strikes it.
    var command: [String: Any] {
        return ["op": "key", "key": key, "mods": mods.map { $0.rawValue }]
    }
}

enum MacKeys {
    /// The most keys a row has: the modifiers' four set the columns, and no row is wider than the panel.
    static let across = 4

    /// Whether a key in a row of [count], sharing [columns] of the panel's four, is wide enough for its symbol
    /// beside its whole word: two columns or more. Narrower, its word goes under its symbol, smaller.
    static func beside(_ count: Int, columns: Int = across) -> Bool {
        return count > 0 && columns / count >= 2
    }

    /// The keys page's first row: what an iPhone's keyboard hasn't, or has only to end its own typing (its Return
    /// puts the panel away; this one leaves it up).
    static let editing = [
        MacKey(name: "escape", symbol: "escape", word: "esc", spoken: "Escape"),
        MacKey(name: "tab", symbol: "arrow.right.to.line", word: "tab", spoken: "Tab"),
        MacKey(name: "delete", symbol: "delete.backward", word: "delete", spoken: "Delete"),
        MacKey(name: "return", symbol: "return", word: "return", spoken: "Return")]

    /// Under them on the left, two over two as a long keyboard has them: Home and Page Up over End and Page Down.
    static let paging = [
        [MacKey(name: "home", symbol: "arrow.up.to.line", word: "home", spoken: "Home"),
         MacKey(name: "pageUp", symbol: "arrow.up.doc", word: "page up", spoken: "Page up")],
        [MacKey(name: "end", symbol: "arrow.down.to.line", word: "end", spoken: "End"),
         MacKey(name: "pageDown", symbol: "arrow.down.doc", word: "page down", spoken: "Page down")]]

    /// And on the right the arrows, drawn as a keyboard's inverted T: Up over Left, Down and Right.
    static let arrows = [
        MacKey(name: "left", symbol: "arrow.left", word: nil, spoken: "Left"),
        MacKey(name: "up", symbol: "arrow.up", word: nil, spoken: "Up"),
        MacKey(name: "down", symbol: "arrow.down", word: nil, spoken: "Down"),
        MacKey(name: "right", symbol: "arrow.right", word: nil, spoken: "Right")]

    /// The media page, a row at a time: what's playing and how loud, the display, then the two that show the
    /// windows and the apps (each half the panel wide, for its name).
    static let media = [
        [MacKey(name: "previous", symbol: "backward.fill", word: "previous", spoken: "Previous"),
         MacKey(name: "playPause", symbol: "playpause.fill", word: "play/pause", spoken: "Play or pause"),
         MacKey(name: "next", symbol: "forward.fill", word: "next", spoken: "Next"),
         MacKey(name: "mute", symbol: "speaker.slash.fill", word: "mute", spoken: "Mute")],
        [MacKey(name: "volumeDown", symbol: "speaker.wave.1.fill", word: "vol down", spoken: "Volume down"),
         MacKey(name: "volumeUp", symbol: "speaker.wave.3.fill", word: "vol up", spoken: "Volume up"),
         MacKey(name: "brightnessDown", symbol: "sun.min.fill", word: "dimmer", spoken: "Brightness down"),
         MacKey(name: "brightnessUp", symbol: "sun.max.fill", word: "brighter", spoken: "Brightness up")],
        [MacKey(name: "missionControl", symbol: "rectangle.3.group", word: "Mission Control", spoken: "Mission Control"),
         MacKey(name: "launchpad", symbol: "square.grid.3x3.fill", word: "Launchpad", spoken: "Launchpad")]]

    /// F1 to F12, four to a row.
    static let function = (1...12).map { MacKey(name: "f\($0)", symbol: nil, word: "F\($0)", spoken: "F\($0)") }

    /// Every key on the pages.
    static var all: [MacKey] {
        return editing + paging.joined() + arrows + media.joined() + function
    }

    /// The shortcuts page, three to a row: the Mac's own, an app's, then a text's. (Any other is its modifier and
    /// the letter, from the iPhone's keyboard.)
    static let shortcuts: [Shortcut] = [
        Shortcut(title: "Spotlight", key: "space", mods: [.command]),
        Shortcut(title: "Switch App", key: "tab", mods: [.command]),
        Shortcut(title: "Full Screen", key: "f", mods: [.control, .command]),
        Shortcut(title: "Close", key: "w", mods: [.command]),
        Shortcut(title: "Quit", key: "q", mods: [.command]),
        Shortcut(title: "Force Quit", key: "escape", mods: [.option, .command]),
        Shortcut(title: "Undo", key: "z", mods: [.command]),
        Shortcut(title: "Copy", key: "c", mods: [.command]),
        Shortcut(title: "Paste", key: "v", mods: [.command])]

    /// [items] a row at a time, [count] to a row (the last may be short).
    static func rows<T>(_ items: [T], of count: Int) -> [[T]] {
        return stride(from: 0, to: items.count, by: count).map { Array(items[$0..<min($0 + count, items.count)]) }
    }

    /// The command that strikes [key] with [mods] (as the Mac Pro names them).
    static func command(_ key: MacKey, mods: [String]) -> [String: Any] {
        return mods.isEmpty ? ["op": "key", "key": key.name] : ["op": "key", "key": key.name, "mods": mods]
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
