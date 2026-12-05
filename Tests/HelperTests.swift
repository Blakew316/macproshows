import Foundation

// Woodruff Watch and its helper together: the app's line to the helper (Sources/HelperLine.swift) and the lines it
// makes of the phone's commands (Sources/Commands.swift), talking to the helper's own code (control/control.c)
// built with a stand-in for the Mac that writes down what it was asked to do (control/tests/serve.c). Tests/run.sh
// builds that when there's a C compiler and says where it is in HELPER; without one these are passed over.

/// The helper, running, with what it was asked to do.
private final class Helper {
    private let process = Process()
    private let log: String
    let socket: String

    /// [box]: the label and text of a text box to have the focus. nil when there's no helper to run.
    init?(socket path: String? = nil, box: (String, String)? = nil) {
        guard let program = ProcessInfo.processInfo.environment["HELPER"] else { return nil }
        let name = "control-\(ProcessInfo.processInfo.processIdentifier)-\(Int.random(in: 0..<1_000_000))"
        socket = path ?? NSTemporaryDirectory() + name + ".sock"
        log = NSTemporaryDirectory() + name + ".log"
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = [socket, log] + (box.map { [$0.0, $0.1] } ?? [])
        guard (try? process.run()) != nil else { return nil }
        // Listening once it answers.
        let line = HelperLine(path: socket)
        guard wait(3, until: { line.ask("hello", timeout: 0.2) != nil }) else { stop(); return nil }
        line.close()
    }

    /// What the Mac would have been asked to do so far, a thing each.
    var did: [String] {
        return ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func stop() {
        process.terminate()
        process.waitUntilExit()
        try? FileManager.default.removeItem(atPath: log)
    }
}

/// Runs [body] with a helper; says so and passes over it when there's none to run.
private func withHelper(box: (String, String)? = nil, _ body: (Helper, HelperLine) -> Void) {
    guard let helper = Helper(box: box) else { print("     (no helper built: passed over)"); return }
    let line = HelperLine(path: helper.socket)
    body(helper, line)
    line.close()
    helper.stop()
}

func helperTests() {
    test("Helper: it says what it is") {
        withHelper { _, line in equal(line.ask("hello", timeout: 2), "control 1") }
    }

    test("Helper: the phone's commands arrive as what they mean") {
        withHelper { helper, line in
            let commands: [[String: Any]] = [
                ["op": "move", "dx": 3.5, "dy": -2], ["op": "click", "right": true, "count": 2],
                ["op": "key", "key": "c", "mods": ["command"]], ["op": "key", "key": "left", "mods": ["option"]],
                ["op": "type", "text": "aé"], ["op": "mods", "mods": ["shift"]], ["op": "press"], ["op": "release"],
                ["op": "mods", "mods": [String]()], ["op": "key", "key": "brightnessUp"], ["op": "scroll", "dx": 0, "dy": -12]]
            for c in commands { check(line.send(Commands.lines(c)), "sent \(c["op"] ?? "")") }
            let want = ["pointer 103 98 -1 0", "button 1 1 2 0", "button 1 0 2 0", "key 8 1 100000", "key 8 0 100000",
                        "key 123 1 a80000", "key 123 0 a80000", "key 0 1 0 0061", "key 0 0 0 0061", "key 0 1 0 00e9",
                        "key 0 0 0 00e9", "key 56 1 20000", "button 0 1 1 20000", "button 0 0 1 20000", "key 56 0 0",
                        "aux 2", "scroll 0 -12 0"]
            check(wait(2) { helper.did.count >= want.count }, "all done")
            equal(helper.did, want)
        }
    }

    test("Helper: unlocking is the box cleared, the password's keys, and Return") {
        withHelper { helper, line in
            for l in Commands.unlock("aB") { check(line.send([l])) }
            let want = ["key 51 1 100000", "key 51 0 100000", "key 0 1 0 0061", "key 0 0 0 0061", "key 11 1 20000 0042",
                        "key 11 0 20000 0042", "key 36 1 0", "key 36 0 0"]
            check(wait(2) { helper.did.count >= want.count }, "all done")
            equal(helper.did, want)
        }
    }

    test("Helper: what the phone stops speaking of is let go, and what it still names is kept") {
        withHelper { helper, line in
            var held = Commands.Held()
            let first: [[String: Any]] = [["op": "mods", "mods": ["command"]], Holding.press]
            for c in first { held.note(c, at: 0); check(line.send(Commands.lines(c))) }
            // Command is said again each second; the button isn't (its let-go was lost on the way).
            for second in 1...5 { held.note(["op": "mods", "mods": ["command"]], at: Double(second)) }
            var gone = held.lapsed(at: 5.5)
            check(line.send(Commands.letGo(buttons: gone.buttons, mods: gone.mods)), "sent")
            var want = ["key 55 1 100000", "button 0 1 1 100000", "button 0 0 1 100000"]
            check(wait(2) { helper.did.count >= want.count }, "the button let go")
            equal(helper.did, want)
            // Then Command goes unsaid as well.
            gone = held.lapsed(at: 20)
            check(line.send(Commands.letGo(buttons: gone.buttons, mods: gone.mods)), "sent")
            want.append("key 55 0 0")
            check(wait(2) { helper.did.count >= want.count }, "Command let go")
            equal(helper.did, want)
        }
    }

    test("Helper: it tells of the text box with the focus") {
        withHelper(box: ("Search", "héllo")) { _, line in
            let box = Commands.Field(label: "Search", text: "héllo", secure: false)
            // (It looks a moment after it's first asked.)
            check(wait(2) { line.ask("state", timeout: 1).flatMap(Commands.state)?.box == box }, "the box, as it is")
            equal(line.ask("state", timeout: 1).flatMap(Commands.state)?.trusted, true)
        }
        withHelper { _, line in
            equal(line.ask("state", timeout: 1).flatMap(Commands.state), Commands.State(trusted: true, box: nil))
        }
    }

    test("HelperLine: with no helper there, nothing is sent and nothing is waited for") {
        let line = HelperLine(path: NSTemporaryDirectory() + "no-helper-\(Int.random(in: 0..<1_000_000)).sock")
        let start = Date()
        check(!line.send(["move 1 1"]))
        check(line.ask("hello", timeout: 2) == nil)
        check(Date().timeIntervalSince(start) < 0.5, "at once")
        check(line.send([]), "nothing to send is sent")
    }

    test("HelperLine: an answer that doesn't come is given up on, and the next one isn't taken for it") {
        withHelper { _, line in
            let start = Date()
            check(line.ask("move 1 1", timeout: 0.3) == nil, "a move has no answer")
            let took = Date().timeIntervalSince(start)
            check(took >= 0.25 && took < 1.5, "after its time: \(took)")
            equal(line.ask("hello", timeout: 2), "control 1")
        }
    }

    test("HelperLine: an answer nobody waited for isn't taken for the next one's") {
        withHelper { _, line in
            check(line.send(["hello"]), "asked without waiting")
            Thread.sleep(forTimeInterval: 0.1)
            equal(line.ask("state", timeout: 2), "1 none")
        }
    }

    test("HelperLine: a helper started again is found again") {
        guard let first = Helper() else { print("     (no helper built: passed over)"); return }
        let line = HelperLine(path: first.socket)
        check(line.send(["aux 1"]))
        check(wait(2) { first.did == ["aux 1"] })
        first.stop()
        guard let second = Helper(socket: first.socket) else { check(false, "started again"); return }
        // (The first thing sent to a helper that has gone can be lost with it: what's asked for is the one after.)
        _ = line.send(["aux 2"])
        check(line.send(["aux 3"]), "sent to the new one")
        check(wait(2) { second.did.contains("aux 3") }, "and done by it: \(second.did)")
        line.close()
        second.stop()
    }
}
