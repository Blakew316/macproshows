import Foundation

// The iPhone app's side of things, where it needs no iPhone to check (remote-ios/Sources/Models.swift, MacKeys.swift,
// MacCommands.swift, Prefs.swift, Route.swift, Sending.swift, PasswordOffer.swift, Holding.swift and DisplayWake.swift):
// what it reads of the Mac Pro's state, its modifier keys, the Mac keys it has, the Commands page's list and its
// search, what the Settings page's choices do to the trackpad, how it judges its lines, when it asks for the Mac
// Pro's password, what it says of what it holds down there, and what its Wake Display button sends. The keys and
// commands it sends are put through the Mac Pro's own reading of them (Sources/Commands.swift), so the two apps
// can't come to mean different things by a name.

func phoneTests() {
    test("Phone: it reads the state the Mac Pro sends") {
        // (As Sources/Remote.swift's sendState writes it.)
        let sent: [String: Any] = [
            "proto": 2, "build": 45, "muted": false, "helper": true, "pointer": true, "control": false, "locked": true,
            "asleep": true, "stayAwake": false, "app": "Finder", "womp": true, "playing": false, "volume": 40,
            "volumeKind": "mac", "direct": ["port": 8793, "hosts": ["192.168.1.20", "Mac-Pro.local"]],
            "lan": [["name": "en0", "mac": "00:11:22:33:44:55", "ip": "192.168.1.20", "bcast": "192.168.1.255"]],
            "typing": ["label": "Search", "text": "up", "secure": false], "screens": ["SNY 1920×1080 60 Hz"]]
        guard let state = MacState.read(sent) else { check(false, "it reads"); return }
        equal(state.screens ?? [], ["SNY 1920×1080 60 Hz"])
        check(MacState.read(["playing": false])?.screens == nil, "a Mac Pro from before it looked for its screens says nothing of them")
        equal(MacState.read(["playing": false, "screens": [String]()])?.screens, [], "one that sees none says so")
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
        equal(Standing.of(configured: false, settled: true, reached: true, online: true, locked: false), Standing(words: "No remote key", level: .bad))
        equal(Standing.of(configured: true, settled: true, reached: true, online: true, locked: false), Standing(words: "Mac Pro", level: .good))
        equal(Standing.of(configured: true, settled: true, reached: true, online: true, locked: true), Standing(words: "Mac Pro is locked", level: .good))
        equal(Standing.of(configured: true, settled: true, reached: true, online: false, locked: false), Standing(words: "Mac Pro is off", level: .waiting))
        equal(Standing.of(configured: true, settled: true, reached: false, online: false, locked: false), Standing(words: "No connection", level: .bad))
        // At home with the internet down the meeting point can't be reached, and the Mac Pro still can.
        equal(Standing.of(configured: true, settled: true, reached: false, online: true, locked: false), Standing(words: "Mac Pro", level: .good))
    }

    test("Phone: just opened, it says it's connecting, not that the Mac Pro is off") {
        let connecting = Standing(words: "Connecting…", level: .waiting)
        equal(Standing.of(configured: true, settled: false, reached: true, online: false, locked: false), connecting)
        equal(Standing.of(configured: true, settled: false, reached: false, online: false, locked: false), connecting)
        equal(Standing.of(configured: true, settled: false, reached: true, online: true, locked: false), Standing(words: "Mac Pro", level: .good),
              "the Mac Pro answering is an answer")
        equal(Standing.of(configured: false, settled: false, reached: true, online: false, locked: false), Standing(words: "No remote key", level: .bad))
        equal(Way.line(configured: true, settled: false, reached: true, online: false, way: .down, delay: nil), "Connecting…")
        equal(Way.line(configured: true, settled: false, reached: true, online: true, way: .direct, delay: 5), "Connected on this network · 5 ms")
    }

    test("Phone: which way its commands go") {
        equal(Way.now(direct: true, live: true, reached: true), .direct)
        equal(Way.now(direct: true, live: false, reached: false), .direct)
        equal(Way.now(direct: false, live: true, reached: true), .meeting)
        equal(Way.now(direct: false, live: false, reached: true), .asking)
        equal(Way.now(direct: false, live: false, reached: false), .down)
        for way in [Way.direct, .meeting, .asking, .down] { check(!way.words.isEmpty, way.rawValue) }
    }

    test("Phone: how the Mac Pro is reached, as its sheet and the Settings page say it") {
        equal(Way.line(configured: false, settled: true, reached: true, online: true, way: .direct, delay: 4), "This build has no remote key")
        equal(Way.line(configured: true, settled: true, reached: true, online: false, way: .asking, delay: nil), "Not answering")
        equal(Way.line(configured: true, settled: true, reached: false, online: false, way: .down, delay: nil), "No connection to the Mac Studio")
        equal(Way.line(configured: true, settled: true, reached: true, online: true, way: .direct, delay: 12), "Connected on this network · 12 ms")
        equal(Way.line(configured: true, settled: true, reached: true, online: true, way: .meeting, delay: nil), "Connected through the Mac Studio")
        equal(Way.line(configured: true, settled: true, reached: false, online: true, way: .direct, delay: 3), "Connected on this network · 3 ms",
              "at home with the internet down it's still reached")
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
        equal(Quiet.pause(after: 50), 3, "and never rarer than every three seconds")
        equal(Quiet.pause(after: -3), 0.3)
    }

    test("Phone: its lines are made again when it moves to another network") {
        check(!Quiet.moved(from: nil, to: "wifi"), "the first word of where it is isn't a move")
        check(!Quiet.moved(from: "wifi", to: "wifi"))
        check(Quiet.moved(from: "wifi", to: "cellular"), "it left the house")
        check(Quiet.moved(from: "cellular", to: "wifi"), "it came home")
        check(Quiet.moved(from: "", to: "wifi"), "it has a network again")
        check(!Quiet.moved(from: "wifi", to: ""), "with no network there's nothing to make a line over")
    }

    test("Phone: the trackpad's travel goes as whole points, the rest kept for the next") {
        var travel = Travel()
        check(travel.take().isEmpty, "nothing moved, nothing to send")
        travel.move(0.2, 0.1)
        check(travel.take().isEmpty, "less than half a point isn't a move yet")
        travel.move(0.2, 0.3)
        travel.move(0.2, 0)
        let made = travel.take()
        equal(made.count, 1)
        equal(made.first?["op"] as? String, "move")
        equal(made.first?["dx"] as? Double, 1)
        equal(made.first?["dy"] as? Double, 0)
        check(travel.take().isEmpty, "what went isn't sent twice")

        // Nothing is lost to the rounding: a slow stroke comes to what it adds up to.
        var slow = Travel(), sent = 0.0
        for _ in 0..<100 {
            slow.move(0.37, 0)
            sent += slow.take().compactMap { $0["dx"] as? Double }.reduce(0, +)
        }
        check(abs(sent - 37) <= 0.5, "a hundred moves of 0.37 came to \(sent)")

        var both = Travel()
        both.scroll(0.6, -0.7)
        check(both.take().isEmpty, "less than a point isn't a scroll yet")
        both.scroll(0.6, -0.7)
        let scrolled = both.take()
        equal(scrolled.first?["op"] as? String, "scroll")
        equal(scrolled.first?["dx"] as? Double, 1)
        equal(scrolled.first?["dy"] as? Double, -1)
        both.move(3, 4)
        both.scroll(5, 6)
        equal(both.take().compactMap { $0["op"] as? String }, ["move", "scroll"], "the move first")
    }

    test("Phone: by request, its commands go one request at a time and in the order they were made") {
        func ops(_ body: [String: Any]?) -> [String] {
            return (body?["batch"] as? [[String: Any]] ?? []).compactMap { $0["op"] as? String }
        }
        var box = Outbox()
        check(box.next() == nil, "nothing waits")
        box.add(["op": "key", "key": "a"], ask: true)
        let first = box.next()
        equal(ops(first?.body), ["key"])
        equal(first?.ask, true)
        check(box.busy, "it's on its way")

        // What's made while that one is on its way waits, and then goes together: none overtakes another.
        box.add(["batch": [["op": "move", "dx": 1, "dy": 0], ["op": "click"]]], ask: false)
        box.add(["op": "type", "text": "b"], ask: false)
        check(box.next() == nil, "one request at a time")
        box.done()
        check(!box.busy)
        let second = box.next()
        equal(ops(second?.body), ["move", "click", "type"])
        equal(second?.ask, false, "the state is asked for only after what wanted it")
        box.done()
        check(box.next() == nil, "and nothing goes twice")

        // One that wants the state asked for after it wants it for the request it goes in.
        box.add(["op": "click"], ask: false)
        box.add(["op": "toggle"], ask: true)
        equal(box.next()?.ask, true)
    }

    test("Phone: when a line comes up, what was waiting to go by request goes down it instead") {
        var box = Outbox()
        check(box.drain() == nil, "nothing waits")
        box.add(["op": "click"], ask: false)
        _ = box.next()
        box.add(["op": "move", "dx": 2, "dy": 0], ask: true)
        box.add(["op": "click"], ask: false)
        let waiting = box.drain()?["batch"] as? [[String: Any]]
        equal(waiting?.compactMap { $0["op"] as? String }, ["move", "click"], "in the order it was made:")
        box.done()
        check(box.next() == nil, "and not by request as well")
    }

    test("Modifiers: one tap is for the next key only") {
        var mods = Modifiers()
        check(!mods.any)
        mods.tap(.command, at: 10)
        equal(mods.hold(.command), .once)
        equal(mods.names, ["command"])
        equal(mods.held, [], "not held until it's tapped again")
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

    test("Modifiers: one down for the next key is down on the Mac Pro meanwhile, so a click finds it there") {
        var mods = Modifiers()
        mods.tap(.option, at: 5)
        equal(mods.kept, ["option"], "kept down there, though only for one key or click")
        equal(mods.held, [], "and not as one that stays")
        equal(mods.strike(), ["option"], "the click (or the key) it goes with")
        equal(mods.kept, [], "then it's let go")
        mods.tap(.shift, at: 6)
        mods.tap(.shift, at: 6.2)
        mods.tap(.command, at: 7)
        equal(mods.kept, ["command", "shift"])
        _ = mods.strike()
        equal(mods.kept, ["shift"], "one that stays is kept through it")
    }

    test("Modifiers: the chip calls a key held only when it stays down") {
        var mods = Modifiers()
        check(mods.said == nil, "none down, nothing said")
        mods.tap(.command, at: 1)
        equal(mods.said?.shown ?? "", "⌘ down", "down for the next key or click: that isn't held")
        equal(mods.said?.spoken ?? "", "Command down on the Mac Pro")
        mods.tap(.shift, at: 2)
        mods.tap(.shift, at: 2.2)
        equal(mods.said?.shown ?? "", "⌘⇧ down", "one of the two goes with the next key")
        equal(mods.said?.spoken ?? "", "Command, Shift down on the Mac Pro")
        _ = mods.strike()
        equal(mods.said?.shown ?? "", "⇧ held", "what's left stays until it's tapped again")
        equal(mods.said?.spoken ?? "", "Shift held on the Mac Pro")
    }

    test("Display nap: offered only to a Mac Pro that sees no screen and wakes for the network") {
        check(DisplayNap.offered(womp: true, screens: []))
        check(!DisplayNap.offered(womp: false, screens: []), "one that wouldn't wake is never put to sleep from here")
        check(!DisplayNap.offered(womp: nil, screens: []), "nor one that doesn't say")
        check(!DisplayNap.offered(womp: true, screens: ["SNY 1920×1080 60 Hz"]), "one that sees its screen needs none")
        check(!DisplayNap.offered(womp: true, screens: nil), "nor one that says nothing of its screens")
    }

    test("Display nap: it's left to sleep, called until it's back, then lit and asked to look") {
        var nap = DisplayNap()
        var did: [String] = []
        // There for 11 s (going to sleep, and the meeting point noticing), away until 31 s, then back; it sees
        // its screen from 37 s.
        for second in 0...60 {
            let now = Double(second)
            let there = now < 11 || now >= 31
            let screens: [String] = now >= 37 ? ["SNY 1920×1080 60 Hz"] : []
            let doing = nap.next(at: now, there: there, screens: screens)
            if doing != .wait { did.append("\(second) \(doing)") }
            if doing == .found || doing == .missed || doing == .stuck { break }
        }
        equal(did, ["19 call", "24 call", "29 call", "31 light", "37 found"])
    }

    test("Display nap: it isn't called while it's still going to sleep") {
        var nap = DisplayNap()
        equal(nap.next(at: 0, there: true, screens: []), .wait)
        equal(nap.next(at: 12, there: false, screens: []), .wait, "just gone")
        equal(nap.next(at: 12 + DisplayNap.asleep - 1, there: false, screens: []), .wait)
        equal(nap.next(at: 12 + DisplayNap.asleep, there: false, screens: []), .call)
        equal(nap.next(at: 12 + DisplayNap.asleep + 1, there: false, screens: []), .wait, "one call at a time")
        equal(nap.next(at: 12 + DisplayNap.asleep + DisplayNap.between, there: false, screens: []), .call)
    }

    test("Display nap: a Mac Pro that never comes back is said to be asleep") {
        var nap = DisplayNap()
        var calls = 0
        var end: DisplayNap.Doing = .wait
        var at = 0.0
        while at < 300 {
            let doing = nap.next(at: at, there: at < 5, screens: [])
            if doing == .call { calls += 1 }
            if doing != .wait && doing != .call { end = doing; break }
            at += 1
        }
        equal(end, .stuck)
        check(calls >= 10, "called many times first: \(calls)")
        check(at <= 5 + DisplayNap.asleep + DisplayNap.calling + 2, "and not for ever: \(at) s")
    }

    test("Display nap: back, and still no screen, is said so") {
        var nap = DisplayNap()
        _ = nap.next(at: 10, there: false, screens: [])
        equal(nap.next(at: 30, there: true, screens: []), .light)
        equal(nap.next(at: 31, there: true, screens: []), .wait, "lit and asked once")
        equal(nap.next(at: 30 + DisplayNap.finding - 1, there: true, screens: []), .wait)
        equal(nap.next(at: 30 + DisplayNap.finding, there: true, screens: []), .missed)
        check(DisplayNap.finding >= DisplayNap.lit + DisplayWake.looking, "it's given the whole of its own look")
    }

    test("Display nap: a Mac Pro that never went to sleep isn't waited on for ever") {
        var nap = DisplayNap()
        equal(nap.next(at: DisplayNap.going - 1, there: true, screens: []), .wait)
        equal(nap.next(at: DisplayNap.going, there: true, screens: []), .missed)
    }

    test("Display nap: a screen it saw before it slept doesn't count as found") {
        var nap = DisplayNap()
        equal(nap.next(at: 1, there: true, screens: ["SNY 1920×1080 60 Hz"]), .wait, "only once it's been away and back")
    }

    test("Display: a Mac Pro that can look for its screens again is asked to, and that's all") {
        for asleep in [true, false, nil] as [Bool?] {
            let steps = DisplayWake.steps(asleep: asleep, looks: true)
            equal(steps.map { $0.op }, ["displayWake"], "whether its display is lit or out")
            equal(steps.first?.after ?? -1, 0)
            equal(DisplayWake.length(asleep: asleep, looks: true), DisplayWake.looking)
        }
    }

    test("Display: one that can't has its display put out, then lit") {
        let steps = DisplayWake.steps(asleep: false, looks: false)
        equal(steps.map { $0.op }, ["displaySleep", "wake"])
        equal(steps.first?.after ?? -1, 0, "put out at once")
        check((steps.last?.after ?? 0) >= 2, "the screen is given time to see the picture go")
        check((steps.last?.after ?? 9) < 5, "and it's lit before a Mac that waits five seconds asks for its password")
        equal(DisplayWake.steps(asleep: nil, looks: false).map { $0.op }, ["displaySleep", "wake"], "one that doesn't say is taken for lit")
    }

    test("Display: one that can't, and whose display is out already, has it only lit") {
        let steps = DisplayWake.steps(asleep: true, looks: false)
        equal(steps.map { $0.op }, ["wake"])
        equal(steps.first?.after ?? -1, 0)
    }

    test("Display: every command it sends is one the Mac Pro carries out") {
        // (Read as text, as the Commands page's are below: none of that file builds without a Mac.)
        let app = (try? String(contentsOfFile: "Sources/Remote.swift", encoding: .utf8)) ?? ""
        check(!app.isEmpty, "Sources/Remote.swift is there to read")
        let sent = DisplayWake.steps(asleep: false, looks: false) + DisplayWake.steps(asleep: true, looks: false)
            + DisplayWake.steps(asleep: false, looks: true)
        equal(Set(sent.map { $0.op }), ["displaySleep", "wake", "displayWake"])
        for step in sent {
            check(app.contains("case \"\(step.op)\":"), "Woodruff Watch carries out \(step.op)")
        }
    }

    test("Display: the button is free again once the picture has had time to come up") {
        check(DisplayWake.length(asleep: true, looks: false) >= 2, "a screen takes a moment to show a picture")
        equal(DisplayWake.length(asleep: false, looks: false) - DisplayWake.length(asleep: true, looks: false),
              DisplayWake.steps(asleep: false, looks: false).last?.after ?? 0, "longer by the time the display is left out")
    }

    test("Display: the Mac Pro is known to look for its screens when it says which it sees") {
        check(DisplayWake.looks(screens: []), "none is still saying")
        check(DisplayWake.looks(screens: ["SNY 1920×1080 60 Hz"]))
        check(!DisplayWake.looks(screens: nil), "one that says nothing of them can't")
    }

    test("Display: the button says so when the Mac Pro looked and saw no screen") {
        check(DisplayWake.missed(screens: []))
        check(!DisplayWake.missed(screens: ["SNY 1920×1080 60 Hz"]))
        check(!DisplayWake.missed(screens: nil), "of a Mac Pro that says nothing of its screens, nothing is said")
    }

    test("Mac keys: every key the phone has is one the Mac Pro knows") {
        equal(Set(MacKeys.all.map { $0.name }).count, MacKeys.all.count, "no key twice")
        for key in MacKeys.all {
            check(!Commands.lines(MacKeys.command(key, mods: [])).isEmpty, "the Mac Pro knows \(key.name)")
            check(!key.spoken.isEmpty, "\(key.name) has a name to be read out")
        }
    }

    test("Mac keys: every key says in words what it is, but the arrows") {
        for key in MacKeys.all where !MacKeys.arrows.contains(key) {
            check(!(key.word ?? "").isEmpty, "\(key.name) has its word on it")
        }
        for key in MacKeys.arrows { check(key.symbol != nil && key.word == nil, "\(key.name) is its arrow alone") }
    }

    test("Mac keys: Escape and the modifiers make one row of five, and so do Tab and the arrows") {
        equal(1 + Modifier.allCases.count, MacKeys.across)
        equal(MacKeys.escape.name, "escape")
        equal(MacKeys.typing.map { $0.name }, ["tab", "left", "up", "down", "right"])
        equal(MacKeys.typing.count, MacKeys.across)
    }

    test("Mac keys: the Commands page has the keys an iPhone's keyboard hasn't four to a row, then F1 to F12") {
        equal(MacKeys.board.map { $0.name }, ["escape", "tab", "delete", "return", "home", "end", "pageUp", "pageDown",
                                              "left", "up", "down", "right"])
        equal(MacKeys.board.count % MacKeys.columns, 0, "no row of them is short")
        equal(MacKeys.function.map { $0.name }, (1...12).map { "f\($0)" })
        equal(MacKeys.function.map { $0.word }, (1...12).map { "F\($0)" })
        equal(MacKeys.function.count % MacKeys.columns, 0, "nor of these")
    }

    test("Mac keys: no word is longer than its key has room for") {
        // (On the narrowest iPhone a key a fifth of a row wide has room for seven small letters, and one a quarter
        // of the page wide for ten.)
        for modifier in Modifier.allCases { check(modifier.word.count <= 7, modifier.word) }
        for key in [MacKeys.escape] + MacKeys.typing { check((key.word ?? "").count <= 7, "\(key.name): \(key.word ?? "")") }
        for key in MacKeys.board + MacKeys.function { check((key.word ?? "").count <= 10, "\(key.name): \(key.word ?? "")") }
    }

    test("Mac keys: a key struck with modifiers is that key with them, to the Mac Pro") {
        equal(Commands.lines(MacKeys.command(MacKeys.arrows[0], mods: ["option", "shift"])), ["key 123 aa0000"])
        equal(Commands.lines(MacKeys.command(MacKeys.function[4], mods: [])), ["key 96 800000"])
        equal(Commands.lines(MacKeys.command(MacKeys.escape, mods: [])), ["key 53 0"])
        equal(Commands.lines(MacKeys.command(MacKeys.board[3], mods: [])), ["key 36 0"], "Return, which leaves the panel as it is")
    }

    test("Mac keys: a key and its modifiers, written as a Mac's menus write them") {
        equal(MacKeys.marks("escape", [.command, .option]), "⌥⌘⎋", "Control, Option, Shift, Command, then the key")
        equal(MacKeys.marks("z", [.command, .shift]), "⇧⌘Z")
        equal(MacKeys.marks("space", [.command]), "⌘Space")
        equal(MacKeys.marks("tab", [.command]), "⌘⇥")
        equal(MacKeys.marks("up", [.control]), "⌃↑")
        equal(MacKeys.marks("3", [.shift, .command]), "⇧⌘3")
        equal(MacKeys.marks("f5", []), "F5")
        equal(MacKeys.marks("playPause", []), "", "a media key has no mark of its own")
    }

    // Every row the Commands page can show: its groups', and a film's while one is on.
    let rows = MacCommands.groups.flatMap { $0.rows } + MacCommands.playing(paused: false).rows
        + MacCommands.playing(paused: true).rows.filter { $0.title == "Play" }
    func row(_ title: String) -> MacCommand {
        guard let found = rows.first(where: { $0.title == title }) else {
            check(false, "there is a command called \(title)")
            return MacCommand(title: title, symbol: "", doing: .op(""))
        }
        return found
    }

    test("Commands: the page's groups, in its order: lists of commands first, then the keys") {
        equal(MacCommands.groups.map { $0.title }, ["Windows", "Apps", "System", "Edit", "Media", "Keys", "F1–F12"])
        for group in MacCommands.groups { check(group.rows.isEmpty != group.keys.isEmpty, "\(group.title) is a list or keys, not both") }
        equal(MacCommands.groups[5].keys, MacKeys.board)
        equal(MacCommands.groups[6].keys, MacKeys.function)
        equal(MacCommands.groups[0].rows.map { $0.title }, ["Mission Control", "Close Window", "Minimize", "Full Screen"])
        equal(MacCommands.groups[1].rows.map { $0.title }, ["Switch App", "Spotlight", "Launchpad", "Quit App", "Force Quit…"])
        equal(MacCommands.groups[2].rows.map { $0.title }, ["Screenshot", "Lock Screen", "Sleep Display"])
    }

    test("Commands: no two have one name, and each has its picture") {
        equal(Set(rows.map { $0.title }).count, rows.count, "no name twice")
        for command in rows { check(!command.symbol.isEmpty, "\(command.title) has a symbol") }
    }

    test("Commands: every one is something the Mac Pro carries out") {
        // (What isn't a key is one of Woodruff Watch's own commands, which only its app's own file names. None of
        // that file builds without a Mac, so it's read here as text: the tests run from the repository's root.)
        let app = (try? String(contentsOfFile: "Sources/Remote.swift", encoding: .utf8)) ?? ""
        check(!app.isEmpty, "Sources/Remote.swift is there to read")
        for command in rows {
            switch command.doing {
            case let .key(name, _):
                check(Commands.own.contains(name) || !Commands.lines(command.command()).isEmpty, "the Mac Pro knows \(name)")
            case let .op(name):
                check(app.contains("case \"\(name)\":"), "Woodruff Watch carries out \(name)")
                equal(command.command()["op"] as? String, name)
                equal(command.command().count, 1, "\(name) is all that's sent")
            case let .seek(by):
                check(app.contains("case \"seek\":"), "Woodruff Watch moves a film on")
                equal(command.command()["op"] as? String, "seek")
                equal(command.command()["by"] as? Double, by)
            }
        }
    }

    test("Commands: each is marked as a Mac's menus mark it") {
        let want = ["Mission Control": "⌃↑", "Close Window": "⌘W", "Minimize": "⌘M", "Full Screen": "⌃⌘F",
                    "Switch App": "⌘⇥", "Spotlight": "⌘Space", "Launchpad": "", "Quit App": "⌘Q", "Force Quit…": "⌥⌘⎋",
                    "Screenshot": "⇧⌘3", "Lock Screen": "⌃⌘Q", "Sleep Display": "",
                    "Copy": "⌘C", "Paste": "⌘V", "Cut": "⌘X", "Undo": "⌘Z", "Redo": "⇧⌘Z", "Select All": "⌘A",
                    "Play/Pause": "", "Next": "", "Previous": "", "Volume Up": "", "Volume Down": "", "Mute": ""]
        let listed = MacCommands.groups.flatMap { $0.rows }
        equal(Set(listed.map { $0.title }), Set(want.keys))
        for command in listed { equal(command.marks, want[command.title] ?? "?", command.title) }
        for command in MacCommands.playing(paused: false).rows { equal(command.marks, "", command.title) }
    }

    test("Commands: what each strikes, to the Mac Pro") {
        let want = ["Close Window": "key 13 100000", "Minimize": "key 46 100000", "Full Screen": "key 3 140000",
                    "Switch App": "key 48 100000", "Spotlight": "key 49 100000", "Quit App": "key 12 100000",
                    "Force Quit…": "key 53 180000", "Screenshot": "key 20 120000", "Copy": "key 8 100000",
                    "Paste": "key 9 100000", "Cut": "key 7 100000", "Undo": "key 6 100000", "Redo": "key 6 120000",
                    "Select All": "key 0 100000", "Next": "aux 17", "Previous": "aux 18"]
        for (title, line) in want { equal(Commands.lines(row(title).command()), [line], title) }
        // (Woodruff Watch's own to carry out: it opens Mission Control and Launchpad by name, whatever their
        // shortcuts are set to, and what plays and how loud are its own to say.)
        let own = ["Mission Control": "missionControl", "Launchpad": "launchpad", "Play/Pause": "playPause",
                   "Volume Up": "volumeUp", "Volume Down": "volumeDown", "Mute": "mute"]
        for (title, key) in own {
            equal(row(title).command()["key"] as? String, key, title)
            check(Commands.own.contains(key), "\(key) is Woodruff Watch's own")
        }
        equal(row("Lock Screen").command()["op"] as? String, "lock")
        equal(row("Sleep Display").command()["op"] as? String, "displaySleep")
    }

    test("Commands: a film's own, while one is on: Pause while it plays and Play while it's paused") {
        equal(MacCommands.playing(paused: false).title, "Now Playing")
        equal(MacCommands.playing(paused: false).rows.map { $0.title },
              ["Pause", "Back 10 Seconds", "Forward 10 Seconds", "Film Full Screen", "Close Film"])
        equal(MacCommands.playing(paused: true).rows.map { $0.title },
              ["Play", "Back 10 Seconds", "Forward 10 Seconds", "Film Full Screen", "Close Film"])
        equal(row("Pause").command()["op"] as? String, "toggle")
        equal(row("Play").command()["op"] as? String, "toggle")
        equal(row("Back 10 Seconds").command()["by"] as? Double, -10)
        equal(row("Forward 10 Seconds").command()["by"] as? Double, 10)
        equal(row("Film Full Screen").command()["op"] as? String, "fullscreen")
        equal(row("Close Film").command()["op"] as? String, "close")
    }

    test("Commands: a modifier that's down goes with a key, in the keyboard's order and never twice") {
        let switchApp = row("Switch App")
        equal(Commands.lines(switchApp.command(with: ["shift"])), ["key 48 120000"], "Shift, to go back through the apps:")
        equal(switchApp.command(with: ["command"])["mods"] as? [String], ["command"])
        equal(switchApp.command(with: ["shift", "control"])["mods"] as? [String], ["control", "command", "shift"])
        equal(row("Next").command()["mods"] as? [String], nil, "none down, none sent")
        equal(row("Lock Screen").command(with: ["shift"]).count, 1, "what isn't a key takes none")
    }

    test("Commands: locking it and putting its display out are this phone's own doing (no password is asked for after)") {
        equal(rows.filter { $0.putsAway }.map { $0.title }, ["Lock Screen", "Sleep Display"])
    }

    test("Commands: the Mac page's strip is Escape and four of the list's own") {
        equal(MacCommands.strip.map { $0.word ?? "" }, ["esc", "windows", "apps", "spotlight"])
        equal(Commands.lines(MacCommands.strip[0].command()), ["key 53 0"])
        equal(MacCommands.strip.dropFirst().map { $0.title }, ["Mission Control", "Launchpad", "Spotlight"])
        for key in MacCommands.strip.dropFirst() { equal(key.doing, row(key.title).doing, key.title) }
        for key in MacCommands.strip { check((key.word ?? "").count <= 9, "\(key.title): its word fits a key a fifth of the page wide") }
    }

    test("Commands: searching finds a command by its name, a key by what it's called, a group by its own") {
        func found(_ query: String) -> [String] {
            return MacCommands.matching(query, in: MacCommands.groups).flatMap { $0.rows.map { $0.title } + $0.keys.map { $0.spoken } }
        }
        equal(found("quit"), ["Quit App", "Force Quit…"])
        equal(found("  SPOT "), ["Spotlight"], "whatever its capitals, and the spaces around it")
        equal(found("force quit"), ["Force Quit…"], "every word has to be in it")
        equal(found("vol up"), ["Volume Up"])
        equal(found("page"), ["Page up", "Page down"])
        equal(found("f1"), ["F1", "F10", "F11", "F12"], "not all twelve, though their group is called F1–F12")
        equal(found("zzz"), [])
        equal(MacCommands.matching("media", in: MacCommands.groups).map { $0.title }, ["Media"])
        equal(found("media").count, 6, "a group's own name brings all of it")
        equal(MacCommands.matching("window", in: MacCommands.groups).first?.rows.map { $0.title }, ["Close Window"],
              "but a command's name comes before its group's")
        equal(MacCommands.matching("", in: MacCommands.groups), MacCommands.groups, "nothing asked for, nothing left out")
        equal(MacCommands.matching("   ", in: MacCommands.groups).count, MacCommands.groups.count)
        equal(MacCommands.matching("pause", in: [MacCommands.playing(paused: false)] + MacCommands.groups).map { $0.title },
              ["Now Playing", "Media"], "a film's own are found while one is on")
    }

    test("Trackpad: at the usual tracking speed the pointer goes as it always did; at the ends, half and twice as far") {
        func near(_ a: Double, _ b: Double, _ what: String = "") { check(abs(a - b) < 1e-9, "\(what) \(a) is \(b)") }
        near(Tracking.factor(Tracking.usual), 1)
        near(Tracking.factor(0), 0.5)
        near(Tracking.factor(1), 2)
        near(Tracking.factor(-3), 0.5, "never slower than the slowest:")
        near(Tracking.factor(7), 2, "nor faster than the fastest:")
        near(Tracking.gain(stroke: 0, setting: Tracking.usual), 1.6)
        near(Tracking.gain(stroke: 40, setting: Tracking.usual), 5.2, "a faster stroke goes further:")
        near(Tracking.gain(stroke: 400, setting: Tracking.usual), 5.2, "up to a point:")
        near(Tracking.gain(stroke: 10, setting: 1), 2 * Tracking.gain(stroke: 10, setting: Tracking.usual))
        check(Tracking.factor(0.75) > Tracking.factor(0.5) && Tracking.factor(0.5) > Tracking.factor(0.25), "it rises all the way")
    }

    test("Trackpad: natural scrolling moves the page with the fingers; without it, against them") {
        equal(Tracking.scroll(12, natural: true), 24)
        equal(Tracking.scroll(-3, natural: true), -6)
        equal(Tracking.scroll(12, natural: false), -24)
        equal(Tracking.scroll(0, natural: false), 0)
    }

    test("Settings: nothing is posed unless the launch asks; what it asks for is shown, the rest as it comes") {
        check(Prefs.posed(nil).isEmpty, "an ordinary launch changes nothing")
        let all = Prefs.posed("strip,closed")
        equal(all[Prefs.strip] as? Bool, true)
        equal(all[Prefs.edgeOpen] as? Bool, false)
        equal(all[Prefs.modifierKeys] as? Bool, true)
        equal(all[Prefs.keyboardButton] as? Bool, true)
        let bare = Prefs.posed("bare")
        equal(bare[Prefs.strip] as? Bool, false)
        equal(bare[Prefs.modifierKeys] as? Bool, false)
        equal(bare[Prefs.keyboardButton] as? Bool, false)
        equal(Set([Prefs.strip, Prefs.modifierKeys, Prefs.keyboardButton, Prefs.edgeOpen, Prefs.speed, Prefs.natural,
                   Prefs.askPassword]).count, 7, "each setting is kept under a name of its own")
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
