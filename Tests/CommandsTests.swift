import Foundation

// The phone's commands for the pointer and the keys, as the lines the helper takes (Sources/Commands.swift): the
// helper of this build (control/control.c) and the one before it (the Woodruff Watch Pointer some Mac Pros still
// have, which knows less).

func commandsTests() {
    test("Commands: the pointer's moves, scrolls and clicks as the helper takes them") {
        equal(Commands.lines(["op": "move", "dx": 3.5, "dy": -2]), ["move 3.500 -2"])
        equal(Commands.lines(["op": "scroll", "dx": 0, "dy": 12.25]), ["scroll 0 12.250"])
        equal(Commands.lines(["op": "click"]), ["click 0 1"])
        equal(Commands.lines(["op": "click", "right": true]), ["click 1 1"])
        equal(Commands.lines(["op": "click", "count": 2]), ["click 0 2"])
        equal(Commands.lines(["op": "click", "button": 2, "count": 9]), ["click 2 3"])
        equal(Commands.lines(["op": "click", "button": 7]), ["click 2 1"])
        equal(Commands.lines(["op": "press"]), ["press 0 1"])
        equal(Commands.lines(["op": "release"]), ["press 0 0"])
        equal(Commands.lines(["op": "press", "button": 1]), ["press 1 1"])
    }

    test("Commands: numbers no pointer could mean do no harm") {
        // (A number beyond what an Int holds would stop the app, turned into one carelessly.)
        equal(Commands.lines(["op": "click", "count": 1e300]), ["click 0 3"])
        equal(Commands.lines(["op": "click", "count": -1e300, "button": -1e300]), ["click 0 1"])
        equal(Commands.lines(["op": "move", "dx": 1e300, "dy": "left"]), ["move 0 0"])
        equal(Commands.lines(["op": "move", "dx": Double.nan, "dy": Double.infinity]), ["move 0 0"])
    }

    test("Commands: a key is struck by its code, with the modifiers asked for") {
        equal(Commands.lines(["op": "key", "key": "return"]), ["key 36 0"])
        equal(Commands.lines(["op": "key", "key": "c", "mods": ["command"]]), ["key 8 100000"])
        equal(Commands.lines(["op": "key", "key": "z", "mods": ["command", "shift"]]), ["key 6 120000"])
        equal(Commands.lines(["op": "key", "key": "left", "mods": ["option"]]), ["key 123 a80000"])
        equal(Commands.lines(["op": "key", "key": "f5"]), ["key 96 800000"])
        equal(Commands.lines(["op": "key", "key": "?", "mods": ["command"]]), ["key 44 120000"], "Shift with a mark that needs it:")
        equal(Commands.lines(["op": "key", "key": "nonsense"]), [])
        equal(Commands.lines(["op": "key"]), [])
    }

    test("Commands: a media key goes as a media key") {
        equal(Commands.lines(["op": "key", "key": "brightnessUp"]), ["aux 2"])
        equal(Commands.lines(["op": "key", "key": "next"]), ["aux 17"])
    }

    test("Commands: text is typed a character at a time, each as its key with what it types") {
        equal(Commands.lines(["op": "type", "text": "aB!"]), ["key 0 0 61", "key 11 20000 42", "key 18 20000 21"])
        equal(Commands.lines(["op": "type", "text": "é"]), ["key 0 0 c3a9"])
        equal(Commands.lines(["op": "type", "text": "\n\t "]), ["key 36 0", "key 48 0", "key 49 0 20"])
        equal(Commands.lines(["op": "type", "text": "\r\n"]), ["key 36 0"])
        equal(Commands.lines(["op": "type", "text": ""]), [])
        equal(Commands.lines(["op": "type"]), [])
    }

    test("Commands: the modifier keys held") {
        equal(Commands.lines(["op": "mods", "mods": ["command"]]), ["mods 100000"])
        equal(Commands.lines(["op": "mods", "mods": [String]()]), ["mods 0"])
        equal(Commands.lines(["op": "mods"]), ["mods 0"])
    }

    test("Commands: what isn't the helper's to do asks nothing of it") {
        for op in ["toggle", "unlock", "hold", "", "seek"] { equal(Commands.lines(["op": op, "password": "x"]), [], op) }
        equal(Commands.lines([:]), [])
    }

    test("Commands: the helper before this one is asked only what it can do") {
        equal(Commands.old(["op": "move", "dx": 3.5, "dy": -2]), ["move 3.500 -2"])
        equal(Commands.old(["op": "scroll", "dx": 1.4, "dy": -7.6]), ["scroll 1 -8"])
        equal(Commands.old(["op": "click"]), ["click 0 1"])
        equal(Commands.old(["op": "click", "right": true, "count": 2]), ["click 1 2"])
        equal(Commands.old(["op": "press"]), ["press 1"])
        equal(Commands.old(["op": "release"]), ["press 0"])
        equal(Commands.old(["op": "key", "key": "return"]), ["key 36"])
        equal(Commands.old(["op": "key", "key": "nonsense"]), [])
        equal(Commands.old(["op": "type", "text": "hi"]), ["type 6869"])
        equal(Commands.old(["op": "type", "text": ""]), [])
        equal(Commands.old(["op": "hold"]), [])
        check(Commands.old(["op": "key", "key": "c", "mods": ["command"]]) == nil, "a key with a modifier")
        check(Commands.old(["op": "key", "key": "?"]) == nil, "a key that needs Shift")
        check(Commands.old(["op": "key", "key": "brightnessUp"]) == nil, "a media key")
        check(Commands.old(["op": "mods", "mods": ["shift"]]) == nil, "a modifier held")
        check(Commands.old(["op": "click", "button": 2]) == nil, "the middle button")
        check(Commands.old(["op": "press", "button": 1]) == nil, "the right button held")
    }

    test("Commands: which helper does it") {
        let move: [String: Any] = ["op": "move", "dx": 1, "dy": 1]
        let copy: [String: Any] = ["op": "key", "key": "c", "mods": ["command"]]
        check(!Commands.route(move, trusted: true, old: true).old, "this build's, when it has the permission")
        check(!Commands.route(move, trusted: false, old: false).old, "and when neither has (macOS may let it through)")
        let fallen = Commands.route(move, trusted: false, old: true)
        check(fallen.old, "the one before, while only it has the permission")
        equal(fallen.lines, ["move 1 1"])
        let tried = Commands.route(copy, trusted: false, old: true)
        check(!tried.old, "but what it can't do is still tried with this build's")
        equal(tried.lines, ["key 8 100000"])
    }

    test("Commands: what's left held") {
        var held = Commands.Held()
        check(!held.any)
        held.note(["op": "press"]); check(held.any, "a button")
        held.note(["op": "mods", "mods": [String]()]); check(held.any, "still the button")
        held.note(["op": "press", "button": 1])
        held.note(["op": "release"]); check(held.any, "the other button")
        held.note(["op": "release", "button": 1]); check(!held.any)
        held.note(["op": "mods", "mods": ["command"]]); check(held.any, "a modifier")
        held.note(["op": "move", "dx": 1]); check(held.any, "moving lets go of nothing")
        held.note(["op": "mods"]); check(!held.any)
        held.note(["op": "press"]); held.note(["op": "mods", "mods": ["shift"]])
        held.clear(); check(!held.any, "everything let go")
    }

    test("Commands: unlocking clears the box, types the password, then Return") {
        equal(Commands.unlock("aB"), ["key 51 100000", "key 0 0 61", "key 11 20000 42", "key 36 0"])
        equal(Commands.oldUnlock("aB"), ["type 6142", "key 36"])
        equal(Commands.unlock(""), [], "nothing to type, nothing done")
        equal(Commands.oldUnlock(""), [])
    }

    test("Commands: which commands are the helper's alone") {
        for op in ["move", "click", "press", "release", "scroll", "type", "mods", "hold"] { check(Commands.direct(["op": op]), op) }
        check(Commands.direct(["op": "key", "key": "a"]))
        check(Commands.direct(["op": "key", "key": "brightnessUp"]))
        for key in ["playPause", "volumeUp", "volumeDown", "mute", "missionControl", "launchpad"] {
            check(!Commands.direct(["op": "key", "key": key]), "\(key) is the app's to do")
        }
        for op in ["toggle", "unlock", "setText", "episodes", ""] { check(!Commands.direct(["op": op]), op) }
    }

    test("Commands: the phone touching the pointer or a key lights a dark display; its word that it still holds something doesn't") {
        for op in ["move", "scroll", "click", "press", "key", "type"] { check(Commands.stirs(["op": op]), op) }
        // (Said each second while something is held: the display would never sleep. And letting go is no touch.)
        for op in ["hold", "mods", "release", "ping", "toggle", "setText", "unlock", ""] { check(!Commands.stirs(["op": op]), op) }
        check(!Commands.stirs([:]))
    }

    test("Commands: the keys that would take the phone's way to this Mac with them") {
        func ending(_ key: String, _ mods: [String]) -> Commands.Ending? {
            return Commands.ending(["op": "key", "key": key, "mods": mods])
        }
        equal(ending("q", ["command"]), .quit)
        equal(ending("q", ["option", "command"]), .quit)
        equal(ending("w", ["command"]), .close)
        equal(ending("W", ["command"]), .close)
        equal(ending("w", ["option", "command"]), .close, "every window:")
        equal(ending("q", ["shift", "command"]), .logOut)
        equal(ending("q", ["option", "shift", "command"]), .logOut)
        equal(ending("Q", ["command"]), .logOut, "a capital brings Shift:")
        check(ending("q", ["control", "command"]) == nil, "Control-Command-Q locks the screen, which the phone can undo")
        check(ending("q", []) == nil, "a letter typed")
        check(ending("w", ["shift"]) == nil)
        check(ending("a", ["command"]) == nil)
        check(ending("escape", ["option", "command"]) == nil)
        check(Commands.ending(["op": "type", "text": "q"]) == nil)
        check(Commands.ending([:]) == nil)
    }

    test("Commands: what the helper says of itself and the text box with the focus") {
        equal(Commands.state("1 none"), Commands.State(trusted: true, box: nil))
        equal(Commands.state("0 none"), Commands.State(trusted: false, box: nil))
        equal(Commands.state("1 536561726368 68656c6c6f 0"),
              Commands.State(trusted: true, box: Commands.Field(label: "Search", text: "hello", secure: false)))
        equal(Commands.state("1 50617373776f7264 - 1"),
              Commands.State(trusted: true, box: Commands.Field(label: "Password", text: "", secure: true)))
        equal(Commands.state("1 - - 0"), Commands.State(trusted: true, box: Commands.Field(label: "", text: "", secure: false)))
        for junk in ["", "nonsense", "2 none", "1", "1 61 62", "1 61 62 7", "1 none none"] { check(Commands.state(junk) == nil, junk) }
    }

    test("Commands: text as hex and back") {
        equal(Commands.hex("hé"), "68c3a9")
        equal(Commands.unhex("68c3a9"), "hé")
        equal(Commands.unhex("-"), "")
        equal(Commands.unhex("6"), "")
        equal(Commands.unhex("68zz69"), "h", "up to what isn't hex")
    }
}
