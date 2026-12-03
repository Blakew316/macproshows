import Foundation

// The Mac keys the phone's keyboard panel has, beyond the ones an iPhone keyboard types: the modifier keys and
// how they're held, the top row (media keys, or F1 to F12 with fn), the arrows, the shortcuts, and what typing
// becomes while a modifier is held. The names are the Mac Pro's (Sources/Keys.swift there); Tests/PhoneTests.swift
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

/// A key on the panel's Mac rows: what the Mac Pro calls it, and a symbol (an SF Symbol's name) or a word to show.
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
    static let escape = MacKey(name: "escape", symbol: nil, word: "esc", spoken: "Escape")

    /// The top row of a Mac's keyboard: its media keys, or F1 to F12 with [fn].
    static func top(fn: Bool) -> [MacKey] {
        if fn { return (1...12).map { MacKey(name: "f\($0)", symbol: nil, word: "F\($0)", spoken: "F\($0)") } }
        return [MacKey(name: "brightnessDown", symbol: "sun.min.fill", word: nil, spoken: "Brightness down"),
                MacKey(name: "brightnessUp", symbol: "sun.max.fill", word: nil, spoken: "Brightness up"),
                MacKey(name: "missionControl", symbol: "rectangle.3.group", word: nil, spoken: "Mission Control"),
                MacKey(name: "launchpad", symbol: "square.grid.3x3.fill", word: nil, spoken: "Launchpad"),
                MacKey(name: "previous", symbol: "backward.fill", word: nil, spoken: "Previous"),
                MacKey(name: "playPause", symbol: "playpause.fill", word: nil, spoken: "Play or pause"),
                MacKey(name: "next", symbol: "forward.fill", word: nil, spoken: "Next"),
                MacKey(name: "mute", symbol: "speaker.slash.fill", word: nil, spoken: "Mute"),
                MacKey(name: "volumeDown", symbol: "speaker.wave.1.fill", word: nil, spoken: "Volume down"),
                MacKey(name: "volumeUp", symbol: "speaker.wave.3.fill", word: nil, spoken: "Volume up")]
    }

    /// Tab and Delete; with [fn], Delete deletes forward.
    static func editing(fn: Bool) -> [MacKey] {
        return [MacKey(name: "tab", symbol: "arrow.right.to.line", word: nil, spoken: "Tab"),
                fn ? MacKey(name: "forwardDelete", symbol: "delete.forward", word: nil, spoken: "Delete forward")
                   : MacKey(name: "delete", symbol: "delete.backward", word: nil, spoken: "Delete")]
    }

    /// The arrows; with [fn], Home, Page Up, Page Down and End, as on a Mac's keyboard.
    static func arrows(fn: Bool) -> [MacKey] {
        if fn {
            return [MacKey(name: "home", symbol: "arrow.up.to.line", word: nil, spoken: "Home"),
                    MacKey(name: "pageUp", symbol: "arrow.up.doc", word: nil, spoken: "Page up"),
                    MacKey(name: "pageDown", symbol: "arrow.down.doc", word: nil, spoken: "Page down"),
                    MacKey(name: "end", symbol: "arrow.down.to.line", word: nil, spoken: "End")]
        }
        return [MacKey(name: "left", symbol: "arrow.left", word: nil, spoken: "Left"),
                MacKey(name: "up", symbol: "arrow.up", word: nil, spoken: "Up"),
                MacKey(name: "down", symbol: "arrow.down", word: nil, spoken: "Down"),
                MacKey(name: "right", symbol: "arrow.right", word: nil, spoken: "Right")]
    }

    static let shortcuts: [Shortcut] = [
        Shortcut(title: "Spotlight", key: "space", mods: [.command]),
        Shortcut(title: "Switch App", key: "tab", mods: [.command]),
        Shortcut(title: "Close", key: "w", mods: [.command]),
        Shortcut(title: "Quit", key: "q", mods: [.command]),
        Shortcut(title: "Force Quit", key: "escape", mods: [.option, .command]),
        Shortcut(title: "Copy", key: "c", mods: [.command]),
        Shortcut(title: "Paste", key: "v", mods: [.command]),
        Shortcut(title: "Undo", key: "z", mods: [.command]),
        Shortcut(title: "Select All", key: "a", mods: [.command]),
        Shortcut(title: "Full Screen", key: "f", mods: [.control, .command])]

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
