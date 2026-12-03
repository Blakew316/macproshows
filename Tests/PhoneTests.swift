import Foundation

// The iPhone app's side of things, where it needs no iPhone to check (remote-ios/Sources/Models.swift, MacKeys.swift,
// Route.swift, PasswordOffer.swift and Holding.swift): what it reads of the Mac Pro's state, its modifier keys, the
// pages of Mac keys on its keyboard panel, how it judges its lines, when it asks for the Mac Pro's password, and
// what it says of what it holds down there. The keys and commands it sends are put through the Mac Pro's own reading of them
// (Sources/Commands.swift), so the two apps can't come to mean different things by a name.

func phoneTests() {
    test("Phone: it reads the state the Mac Pro sends") {
        // (As Sources/Remote.swift's sendState writes it.)
        let sent: [String: Any] = [
            "proto": 2, "build": 45, "muted": false, "helper": true, "pointer": true, "control": false, "locked": true,
            "asleep": true, "stayAwake": false, "app": "Finder", "womp": true, "playing": false, "volume": 40,
            "volumeKind": "mac", "direct": ["port": 8793, "hosts": ["192.168.1.20", "Mac-Pro.local"]],
            "lan": [["name": "en0", "mac": "00:11:22:33:44:55", "ip": "192.168.1.20", "bcast": "192.168.1.255"]],
            "typing": ["label": "Search", "text": "up", "secure": false]]
        guard let state = MacState.read(sent) else { check(false, "it reads"); return }
        equal(state.locked, true)
        equal(state.asleep, true)
        equal(state.stayAwake, false)
        equal(state.control, false)
        equal(state.pointer, true)
        equal(state.helper, true)
        equal(state.app, "Finder")
        equal(state.build, 45)
        equal(state.womp, true)
        equal(state.direct, DirectWay(port: 8793, hosts: ["192.168.1.20", "Mac-Pro.local"]))
        equal(state.typing, TypingBox(label: "Search", text: "up", secure: false))
        equal(state.volume, 40)
        equal(state.playing, false)
    }

    test("Phone: a state from the Mac Pro's app before this one still reads") {
        let sent: [String: Any] = ["playing": true, "title": "Up", "titleID": "x", "pos": 10, "dur": 100, "paused": false,
                                   "muted": false, "pointer": true, "volume": 30, "volumeKind": "mac"]
        guard let state = MacState.read(sent) else { check(false, "it reads"); return }
        equal(state.title, "Up")
        equal(state.pos, 10)
        check(state.locked == nil && state.direct == nil && state.control == nil && state.build == nil, "nothing it didn't say")
    }

    test("Phone: what isn't a state isn't taken for one") {
        check(MacState.read(nil) == nil)
        check(MacState.read("locked") == nil)
        check(MacState.read([String: Any]()) == nil, "the meeting point's {} for a Mac Pro it never met")
        check(MacState.read(["playing": "yes"]) == nil)
    }

    test("Phone: the status chip's words") {
        equal(Standing.of(configured: false, reached: true, online: true, locked: false), Standing(words: "No remote key", level: .bad))
        equal(Standing.of(configured: true, reached: true, online: true, locked: false), Standing(words: "Mac Pro", level: .good))
        equal(Standing.of(configured: true, reached: true, online: true, locked: true), Standing(words: "Mac Pro is locked", level: .good))
        equal(Standing.of(configured: true, reached: true, online: false, locked: false), Standing(words: "Mac Pro is off", level: .waiting))
        equal(Standing.of(configured: true, reached: false, online: false, locked: false), Standing(words: "No connection", level: .bad))
        // At home with the internet down the meeting point can't be reached, and the Mac Pro still can.
        equal(Standing.of(configured: true, reached: false, online: true, locked: false), Standing(words: "Mac Pro", level: .good))
    }

    test("Phone: which way its commands go") {
        equal(Way.now(direct: true, live: true, reached: true), .direct)
        equal(Way.now(direct: true, live: false, reached: false), .direct)
        equal(Way.now(direct: false, live: true, reached: true), .meeting)
        equal(Way.now(direct: false, live: false, reached: true), .asking)
        equal(Way.now(direct: false, live: false, reached: false), .down)
        for way in [Way.direct, .meeting, .asking, .down] { check(!way.words.isEmpty, way.rawValue) }
    }

    test("Phone: a line is given up on after four beats of silence, and never before four seconds") {
        check(!Quiet.dead(silence: 3.9, beat: 1))
        check(Quiet.dead(silence: 4.1, beat: 1))
        check(!Quiet.dead(silence: 4.1, beat: 2), "a slower beat is given longer")
        check(Quiet.dead(silence: 8.1, beat: 2))
        check(!Quiet.dead(silence: 3, beat: 0.2), "a second or two of nothing is a phone's network, not a dead line")
        check(!Quiet.dead(silence: 600, beat: 0), "a meeting point that doesn't say how often it speaks isn't judged")
    }

    test("Phone: a line that won't come up is tried again a little later each time") {
        equal(Quiet.pause(after: 0), 0.3)
        check(Quiet.pause(after: 1) > Quiet.pause(after: 0) && Quiet.pause(after: 2) > Quiet.pause(after: 1))
        equal(Quiet.pause(after: 50), 5, "and never rarer than every five seconds")
        equal(Quiet.pause(after: -3), 0.3)
    }

    test("Modifiers: one tap is for the next key only") {
        var mods = Modifiers()
        check(!mods.any)
        mods.tap(.command, at: 10)
        equal(mods.hold(.command), .once)
        equal(mods.names, ["command"])
        equal(mods.held, [], "the Mac Pro isn't told to keep it down")
        equal(mods.strike(), ["command"])
        equal(mods.hold(.command), .off, "let go once a key was struck with it")
        equal(mods.strike(), [])
    }

    test("Modifiers: a second quick tap holds it until it's tapped again") {
        var mods = Modifiers()
        mods.tap(.command, at: 10)
        mods.tap(.command, at: 10.3)
        equal(mods.hold(.command), .held)
        equal(mods.held, ["command"])
        equal(mods.strike(), ["command"])
        equal(mods.hold(.command), .held, "still held after a key")
        mods.tap(.command, at: 60)
        equal(mods.hold(.command), .off)
        equal(mods.held, [])
    }

    test("Modifiers: a second tap that isn't quick lets it go") {
        var mods = Modifiers()
        mods.tap(.shift, at: 10)
        mods.tap(.shift, at: 11)
        equal(mods.hold(.shift), .off)
        check(!mods.any)
    }

    test("Modifiers: several together, named in the keyboard's order") {
        var mods = Modifiers()
        mods.tap(.shift, at: 1)
        mods.tap(.command, at: 2)
        mods.tap(.control, at: 3)
        mods.tap(.control, at: 3.1)
        equal(mods.names, ["control", "command", "shift"])
        equal(mods.held, ["control"])
        equal(Commands.lines(["op": "key", "key": "4", "mods": mods.names]), ["key 21 160000"], "the Mac Pro's reading of them:")
        equal(mods.strike(), ["control", "command", "shift"])
        equal(mods.names, ["control"])
        mods.clear()
        check(!mods.any)
        equal(mods.held, [])
    }

    test("Mac keys: every key on the phone's pages is one the Mac Pro knows") {
        equal(Set(MacKeys.all.map { $0.name }).count, MacKeys.all.count, "no key twice")
        for key in MacKeys.all {
            let command = MacKeys.command(key, mods: [])
            check(Commands.own.contains(key.name) || !Commands.lines(command).isEmpty, "the Mac Pro knows \(key.name)")
            check(!key.spoken.isEmpty, "\(key.name) has a name to be read out")
        }
    }

    test("Mac keys: every key says in words what it is, but the arrows") {
        for key in MacKeys.all where !MacKeys.arrows.contains(key) {
            check(!(key.word ?? "").isEmpty, "\(key.name) has its word on it")
        }
        for key in MacKeys.arrows { check(key.symbol != nil && key.word == nil, "\(key.name) is its arrow alone") }
    }

    test("Mac keys: no row has more keys than the modifiers' four, and no page more than three rows") {
        equal(Modifier.allCases.count, MacKeys.across)
        equal(MacKeys.editing.count, MacKeys.across)
        // (The four that page sit two over two, beside the arrows' inverted T: two rows for both.)
        equal(MacKeys.paging.map { $0.count }, [2, 2])
        equal(MacKeys.arrows.map { $0.name }, ["left", "up", "down", "right"])
        check(MacKeys.media.count <= 3, "the media keys' rows")
        for row in MacKeys.media { check(row.count <= MacKeys.across, "\(row.map { $0.name })") }
        equal(MacKeys.rows(MacKeys.function, of: MacKeys.across).map { $0.map { $0.name } },
              [["f1", "f2", "f3", "f4"], ["f5", "f6", "f7", "f8"], ["f9", "f10", "f11", "f12"]])
        equal(MacKeys.rows(MacKeys.shortcuts, of: 3).map { $0.count }, [3, 3, 3], "three rows of three shortcuts")
        equal(MacKeys.rows([1, 2, 3, 4, 5], of: 2), [[1, 2], [3, 4], [5]], "a last row may be short")
        equal(MacKeys.rows([Int](), of: 4), [])
    }

    test("Mac keys: no word is longer than its key has room for") {
        // (A key a quarter of the panel wide, on the narrowest iPhone, has room for ten small letters; one of
        // fewer in its row for as many more. A shortcut's key is a third wide and its name is larger.)
        for key in MacKeys.editing + MacKeys.paging.joined() + MacKeys.function {
            check((key.word ?? "").count <= 10, "\(key.name): \(key.word ?? "")")
        }
        for row in MacKeys.media {
            for key in row { check((key.word ?? "").count <= 40 / row.count, "\(key.name): \(key.word ?? "")") }
        }
        for shortcut in MacKeys.shortcuts { check(shortcut.title.count <= 11, shortcut.title) }
        for page in KeyPage.allCases { check(page.title.count <= 9, page.title) }
        for modifier in Modifier.allCases { check(modifier.word.count <= 10, modifier.word) }
    }

    test("Mac keys: a key's word goes beside its symbol only where the key is two columns wide") {
        // (The media page's last row: two keys across the panel's four columns.)
        check(MacKeys.beside(MacKeys.media[2].count), "Mission Control and Launchpad")
        // (The four that page are two to a row as well, but in half the panel: a column each, like a modifier.
        // Beside its symbol "page up" was cut to "page…" there.)
        for row in MacKeys.paging { check(!MacKeys.beside(row.count, columns: 2), "\(row.map { $0.name })") }
        check(!MacKeys.beside(MacKeys.editing.count), "four to a row")
        check(!MacKeys.beside(3), "three to a row")
        check(!MacKeys.beside(0), "no keys")
    }

    test("Mac keys: the pages, as their tabs read") {
        equal(KeyPage.allCases.map { $0.title }, ["Keys", "Shortcuts", "Media", "F1–F12"])
        equal(KeyPage(rawValue: "media"), .media, "a page is known by its name (the simulator's pictures ask for one)")
    }

    test("Mac keys: the keys page is what an iPhone's keyboard hasn't, the F keys have a page of their own") {
        equal(MacKeys.editing.map { $0.name }, ["escape", "tab", "delete", "return"])
        equal(MacKeys.editing.map { $0.word }, ["esc", "tab", "delete", "return"])
        equal(MacKeys.paging.map { $0.map { $0.name } }, [["home", "pageUp"], ["end", "pageDown"]])
        equal(MacKeys.function.map { $0.name }, (1...12).map { "f\($0)" })
        equal(MacKeys.function.map { $0.word }, (1...12).map { "F\($0)" })
    }

    test("Mac keys: the media page is what's playing and how loud, the display, then windows and apps") {
        equal(MacKeys.media.map { $0.map { $0.name } }, [["previous", "playPause", "next", "mute"],
                                                         ["volumeDown", "volumeUp", "brightnessDown", "brightnessUp"],
                                                         ["missionControl", "launchpad"]])
    }

    test("Mac keys: a key struck with modifiers is that key with them, to the Mac Pro") {
        equal(Commands.lines(MacKeys.command(MacKeys.arrows[0], mods: ["option", "shift"])), ["key 123 aa0000"])
        equal(Commands.lines(MacKeys.command(MacKeys.function[4], mods: [])), ["key 96 800000"])
        equal(Commands.lines(MacKeys.command(MacKeys.media[1][3], mods: [])), ["aux 2"])
        equal(Commands.lines(MacKeys.command(MacKeys.editing[3], mods: [])), ["key 36 0"], "Return, which leaves the panel up")
    }

    test("Mac keys: each shortcut strikes what its marks say") {
        let want: [String: (String, [String])] = [
            "Spotlight": ("⌘Space", ["key 49 100000"]), "Switch App": ("⌘⇥", ["key 48 100000"]),
            "Close": ("⌘W", ["key 13 100000"]), "Quit": ("⌘Q", ["key 12 100000"]),
            "Force Quit": ("⌥⌘Esc", ["key 53 180000"]), "Copy": ("⌘C", ["key 8 100000"]),
            "Paste": ("⌘V", ["key 9 100000"]), "Undo": ("⌘Z", ["key 6 100000"]),
            "Full Screen": ("⌃⌘F", ["key 3 140000"])]
        equal(Set(MacKeys.shortcuts.map { $0.title }), Set(want.keys))
        equal(MacKeys.shortcuts.count, want.count, "none twice")
        for shortcut in MacKeys.shortcuts {
            guard let (marks, lines) = want[shortcut.title] else { continue }
            equal(shortcut.marks, marks, shortcut.title)
            equal(Commands.lines(shortcut.command), lines, shortcut.title)
        }
    }

    test("The password: asked for once when the Mac Pro is there and locked, and again the next time it locks") {
        var offer = PasswordOffer()
        check(offer.ask(there: true, locked: true, at: 100), "there and locked: asked")
        check(!offer.ask(there: true, locked: true, at: 101), "still locked: not asked twice")
        check(!offer.ask(there: true, locked: false, at: 110), "unlocked: nothing to ask")
        check(offer.ask(there: true, locked: true, at: 500), "locked again: asked again")
    }

    test("The password: never asked of a Mac Pro that isn't there, whatever was last heard of it") {
        var offer = PasswordOffer()
        check(!offer.ask(there: false, locked: true, at: 100), "away, last heard of locked: not asked")
        check(!offer.ask(there: false, locked: true, at: 400), "still away: not asked")
        check(offer.ask(there: true, locked: true, at: 401), "it's back, and locked: asked now")
    }

    test("The password: a line that comes straight back doesn't ask again; a Mac Pro back after a sleep does") {
        var offer = PasswordOffer()
        check(offer.ask(there: true, locked: true, at: 100), "asked")
        check(!offer.ask(there: false, locked: true, at: 110), "the line went")
        check(!offer.ask(there: true, locked: true, at: 113), "back three seconds later: the same occasion")
        check(!offer.ask(there: false, locked: true, at: 200), "gone again")
        check(!offer.ask(there: false, locked: true, at: 220), "(heard twice that it's gone: counted from the first)")
        check(offer.ask(there: true, locked: true, at: 200 + PasswordOffer.gone), "back after long enough to have slept: asked")
    }

    test("The password: not asked when this phone locked the Mac Pro a moment ago") {
        var offer = PasswordOffer()
        check(!offer.ask(there: true, locked: false, at: 90), "unlocked")
        offer.phoneLocked(at: 100)
        check(!offer.ask(there: true, locked: true, at: 102), "the lock the phone asked for: not asked")
        check(!offer.ask(there: true, locked: true, at: 300), "nor later, while it stays locked")
        check(!offer.ask(there: true, locked: false, at: 400), "unlocked")
        check(offer.ask(there: true, locked: true, at: 400 + PasswordOffer.own), "a lock long after: asked")
    }

    test("The password: a Mac Pro the phone put to sleep is asked about when it's back and locked") {
        var offer = PasswordOffer()
        offer.phoneLocked(at: 100)
        check(!offer.ask(there: true, locked: true, at: 101), "locked by the phone: not asked")
        check(!offer.ask(there: false, locked: true, at: 105), "asleep")
        check(offer.ask(there: true, locked: true, at: 105 + PasswordOffer.gone), "woken later, still locked: asked")
    }

    test("Typing by hand: what was added is typed, what was taken off the end deleted") {
        func lines(_ old: String, _ new: String, _ mods: [String] = []) -> [String] {
            return Strokes.typed(from: old, to: new, mods: mods).flatMap { Commands.lines($0) }
        }
        equal(lines("ab", "abc"), ["key 8 0 63"])
        equal(lines("abc", "ab"), ["key 51 0"])
        equal(lines("abc", "abX"), ["key 51 0", "key 7 20000 58"])
        equal(lines("abc", "abc"), [])
        equal(lines("", ""), [])
        equal(lines("héllo", "hé"), ["key 51 0", "key 51 0", "key 51 0"], "a letter with an accent is one letter:")
        equal(Strokes.typed(from: "a", to: "abc", mods: []).count, 1, "what's added goes as one piece of text")
    }

    test("Typing by hand: with a modifier held a letter is a shortcut, not a letter typed") {
        func lines(_ old: String, _ new: String, _ mods: [String]) -> [String] {
            return Strokes.typed(from: old, to: new, mods: mods).flatMap { Commands.lines($0) }
        }
        equal(lines("", "c", ["command"]), ["key 8 100000"])
        equal(lines("ab", "abq", ["command"]), ["key 12 100000"])
        equal(lines("", "Z", ["command"]), ["key 6 120000"], "a capital brings Shift:")
        equal(lines("", " ", ["command"]), ["key 49 100000"])
        equal(lines("ab", "a", ["command"]), ["key 51 100000"], "and Delete goes with it too:")
        equal(lines("", "é", ["command"]), [], "a letter no key types is no shortcut")
    }

    test("Holding: each second the phone says the modifier keys it holds, and that the button is down, each by itself") {
        let both = Holding.said(pressed: true, mods: ["command", "shift"])
        equal(both.count, 2)
        equal(both.first?["op"] as? String, "mods")
        equal(both.first?["mods"] as? [String], ["command", "shift"])
        equal(both.last?["op"] as? String, "hold")
        equal(Holding.said(pressed: true, mods: []).map { $0["op"] as? String }, ["hold"])
        equal(Holding.said(pressed: false, mods: ["option"]).map { $0["op"] as? String }, ["mods"])
        equal(Holding.said(pressed: false, mods: []).count, 0, "nothing held, nothing said")
    }

    test("Holding: a drag with Command held lasts on the Mac Pro for as long as the phone says both, and no longer") {
        var held = Commands.Held()
        held.note(["op": "mods", "mods": ["command"]], at: 0)
        held.note(Holding.press, at: 0)
        for second in 1...30 {
            for word in Holding.said(pressed: true, mods: ["command"]) { held.note(word, at: Double(second)) }
            let gone = held.lapsed(at: Double(second) + 0.9)
            check(!gone.buttons && !gone.mods, "second \(second)")
        }
        // The finger lifts, and the phone's word of it is lost on the way: Command is still said, and the pointer moves.
        for second in 31...40 {
            for word in Holding.said(pressed: false, mods: ["command"]) { held.note(word, at: Double(second)) }
            held.note(["op": "move", "dx": 2], at: Double(second))
        }
        var gone = held.lapsed(at: 40.5)
        check(gone.buttons, "the Mac Pro lets go of the button by itself")
        check(!gone.mods, "and keeps Command")
        // Then Command is let go, and that word is lost too.
        for second in 41...50 { held.note(["op": "move", "dx": 2], at: Double(second)) }
        gone = held.lapsed(at: 50.5)
        check(gone.mods && !gone.buttons, "Command goes the same way")
        check(!held.any)
    }

    test("Holding: the last finger lifting lets go of a drag, also one a second finger joined to scroll") {
        equal(Holding.lift(dragging: true, scrolled: false), Holding.Lift(release: true, flick: false, tap: false))
        equal(Holding.lift(dragging: true, scrolled: true), Holding.Lift(release: true, flick: true, tap: false))
        equal(Holding.lift(dragging: false, scrolled: true), Holding.Lift(release: false, flick: true, tap: false))
        equal(Holding.lift(dragging: false, scrolled: false), Holding.Lift(release: false, flick: false, tap: true))
    }
}
