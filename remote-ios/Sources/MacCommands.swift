import Foundation

// The Commands page's list: what a Mac's own menus and keyboard do that a trackpad can't, each by its name with
// its shortcut beside it, as a menu writes them. A tap carries one out on the Mac Pro; the page's search finds
// one by its name. The page draws what's here (CommandsView.swift) and adds nothing of its own, so a command is
// added or renamed in this file alone. The keys' names and the other commands are the Mac Pro's
// (Sources/Keys.swift and Sources/Remote.swift there): Tests/PhoneTests.swift checks every one against them.
// Nothing here needs an iPhone.

/// One line of the list.
struct MacCommand: Identifiable, Equatable {
    /// What it does on the Mac Pro.
    enum Doing: Equatable {
        /// A key struck, with its modifiers.
        case key(String, [Modifier])
        /// Another of Woodruff Watch's commands, by its name ("lock", "toggle").
        case op(String)
        /// The film it's showing moved on by so many seconds (back, when fewer than none).
        case seek(Double)
    }

    var title: String
    /// Its picture: an SF Symbol's name.
    var symbol: String
    var doing: Doing
    /// What's written beside it where that isn't its key's own marks: Mission Control's "⌃↑", though the Mac Pro
    /// opens it by name (whatever its shortcut is set to there).
    var shown: String? = nil
    /// The short word on its key, where the Mac page's strip has it as one.
    var word: String? = nil
    var id: String { title }

    /// Its shortcut, as a Mac's menus write it; nothing for one that has none.
    var marks: String {
        if let shown { return shown }
        guard case let .key(key, mods) = doing else { return "" }
        return MacKeys.marks(key, mods)
    }

    /// Locking the Mac Pro, or putting its display out: the lock that follows is this phone's own doing, and its
    /// password isn't asked for straight after (PasswordOffer.swift).
    var putsAway: Bool {
        return doing == .op("lock") || doing == .op("displaySleep")
    }

    /// The command that carries it out, with the modifier keys that are [down] as well as its own (as the Mac Pro
    /// names them; Shift, to go back through the apps). What isn't a key takes none.
    func command(with down: [String] = []) -> [String: Any] {
        switch doing {
        case let .key(key, mods):
            let all = Set(mods.map { $0.rawValue } + down)
            let names = Modifier.allCases.map { $0.rawValue }.filter(all.contains)
            return names.isEmpty ? ["op": "key", "key": key] : ["op": "key", "key": key, "mods": names]
        case let .op(name):
            return ["op": name]
        case let .seek(by):
            return ["op": "seek", "by": by]
        }
    }
}

/// A part of the list under one heading: lines of commands, or keys drawn as a keyboard's (never both).
struct CommandGroup: Identifiable, Equatable {
    var title: String
    var rows: [MacCommand] = []
    var keys: [MacKey] = []
    var id: String { title }

    var isEmpty: Bool {
        return rows.isEmpty && keys.isEmpty
    }
}

enum MacCommands {
    private static let missionControl = MacCommand(title: "Mission Control", symbol: "rectangle.3.group",
                                                   doing: .key("missionControl", []), shown: "⌃↑", word: "windows")
    private static let launchpad = MacCommand(title: "Launchpad", symbol: "square.grid.3x3",
                                              doing: .key("launchpad", []), word: "apps")
    private static let spotlight = MacCommand(title: "Spotlight", symbol: "magnifyingglass",
                                              doing: .key("space", [.command]), word: "spotlight")

    /// The list, in the page's order: the windows, the apps, the Mac itself, a text, what's playing and how loud;
    /// then the keys an iPhone's keyboard hasn't and F1 to F12, drawn as a keyboard's.
    static let groups = [
        CommandGroup(title: "Windows", rows: [
            missionControl,
            MacCommand(title: "Close Window", symbol: "xmark.square", doing: .key("w", [.command])),
            MacCommand(title: "Minimize", symbol: "minus.square", doing: .key("m", [.command])),
            MacCommand(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", doing: .key("f", [.control, .command]))]),
        CommandGroup(title: "Apps", rows: [
            MacCommand(title: "Switch App", symbol: "square.on.square", doing: .key("tab", [.command])),
            spotlight,
            launchpad,
            MacCommand(title: "Quit App", symbol: "xmark.circle", doing: .key("q", [.command])),
            MacCommand(title: "Force Quit…", symbol: "exclamationmark.octagon", doing: .key("escape", [.option, .command]))]),
        CommandGroup(title: "System", rows: [
            MacCommand(title: "Screenshot", symbol: "camera.viewfinder", doing: .key("3", [.shift, .command])),
            MacCommand(title: "Lock Screen", symbol: "lock", doing: .op("lock"), shown: "⌃⌘Q"),
            MacCommand(title: "Sleep Display", symbol: "moon", doing: .op("displaySleep"))]),
        CommandGroup(title: "Edit", rows: [
            MacCommand(title: "Copy", symbol: "doc.on.doc", doing: .key("c", [.command])),
            MacCommand(title: "Paste", symbol: "doc.on.clipboard", doing: .key("v", [.command])),
            MacCommand(title: "Cut", symbol: "scissors", doing: .key("x", [.command])),
            MacCommand(title: "Undo", symbol: "arrow.uturn.backward", doing: .key("z", [.command])),
            MacCommand(title: "Redo", symbol: "arrow.uturn.forward", doing: .key("z", [.shift, .command])),
            MacCommand(title: "Select All", symbol: "square.dashed", doing: .key("a", [.command]))]),
        CommandGroup(title: "Media", rows: [
            MacCommand(title: "Play/Pause", symbol: "playpause", doing: .key("playPause", [])),
            MacCommand(title: "Next", symbol: "forward.end", doing: .key("next", [])),
            MacCommand(title: "Previous", symbol: "backward.end", doing: .key("previous", [])),
            MacCommand(title: "Volume Up", symbol: "speaker.wave.3", doing: .key("volumeUp", [])),
            MacCommand(title: "Volume Down", symbol: "speaker.wave.1", doing: .key("volumeDown", [])),
            MacCommand(title: "Mute", symbol: "speaker.slash", doing: .key("mute", []))]),
        CommandGroup(title: "Keys", keys: MacKeys.board),
        CommandGroup(title: "F1–F12", keys: MacKeys.function)]

    /// A film's own, which head the list while Woodruff Watch shows one: [paused], it offers Play, else Pause.
    static func playing(paused: Bool) -> CommandGroup {
        return CommandGroup(title: "Now Playing", rows: [
            MacCommand(title: paused ? "Play" : "Pause", symbol: paused ? "play" : "pause", doing: .op("toggle")),
            MacCommand(title: "Back 10 Seconds", symbol: "gobackward.10", doing: .seek(-10)),
            MacCommand(title: "Forward 10 Seconds", symbol: "goforward.10", doing: .seek(10)),
            MacCommand(title: "Film Full Screen", symbol: "arrow.up.left.and.arrow.down.right", doing: .op("fullscreen")),
            MacCommand(title: "Close Film", symbol: "xmark", doing: .op("close"))])
    }

    /// The Mac page's strip, when Settings puts it there: Escape, then three of the list's own as keys. (Its
    /// fifth key plays and pauses, which the page works out for itself.)
    static let strip = [
        MacCommand(title: "Escape", symbol: "escape", doing: .key("escape", []), word: "esc"),
        missionControl, launchpad, spotlight]

    /// What of [groups] the search for [query] finds: in each, the commands and keys with every word of it in
    /// their names, whatever its capitals. A group none of whose own are found, but whose heading has every
    /// word, is found whole ("media"). Nothing asked for finds everything.
    static func matching(_ query: String, in groups: [CommandGroup]) -> [CommandGroup] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return groups }
        func has(_ text: String) -> Bool {
            let low = text.lowercased()
            return words.allSatisfy { low.contains($0) }
        }
        return groups.compactMap { group in
            var found = group
            found.rows = group.rows.filter { has($0.title) }
            found.keys = group.keys.filter { has($0.spoken) }
            if !found.isEmpty { return found }
            return has(group.title) ? group : nil
        }
    }
}
