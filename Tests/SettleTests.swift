import Foundation

// Where the Mac Pro's app lives and which build it keeps (Sources/Settle.swift): what a copy opened outside
// Applications does, which builds are taken, and the update itself run for real by /bin/sh against folders that
// stand in for the app, with a stand-in for macOS's `open`: a build that says it came up is kept, one that doesn't
// (or can't be copied) is taken out again and the one before it put back.

/// What `Settle.move` says for a copy of build 100 opened in iCloud Drive.
private func move(there: Int?, opened: Int?, here: String = "/Users/b/iCloud/Woodruff Watch.app", stay: Bool = false,
                  dev: Bool = false, writable: Bool = true) -> Settle.Move {
    return Settle.move(here: here, place: "/Applications/Woodruff Watch.app", build: 100, there: there, opened: opened,
                       stay: stay, dev: dev, writable: writable)
}

/// A folder of the test's own, removed when [body] is done.
private func scratch(_ body: (URL) -> Void) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("settle-\(ProcessInfo.processInfo.processIdentifier)-\(UInt32.random(in: 0 ... 999_999))")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    body(dir)
    try? FileManager.default.removeItem(at: dir)
}

private func write(_ text: String, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? text.write(to: url, atomically: true, encoding: .utf8)
}

private func read(_ url: URL) -> String? {
    return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A stand-in for an app of build [build] in [dir]: one that comes up writes its number in the mark, as the app does.
private func app(_ dir: URL, build: Int, comesUp: Bool) {
    try? FileManager.default.removeItem(at: dir)
    write("\(build)", dir.appendingPathComponent("Contents/build"))
    write(comesUp ? "up" : "dead", dir.appendingPathComponent("Contents/kind"))
}

/// Runs the update of [target] to the build in [new] under /bin/sh, with `open` standing for macOS's: it "opens" a
/// stand-in app by writing its build in the mark when that app is one that comes up. The update's exit status.
private func update(in dir: URL, new: URL, target: URL, build: Int, wait: Int = 2, kept: URL? = nil) -> Int32 {
    let bin = dir.appendingPathComponent("bin")
    let open = bin.appendingPathComponent("open")
    let mark = dir.appendingPathComponent("opened").path
    write("""
    #!/bin/sh
    echo "$1" >> \(Settle.q(dir.appendingPathComponent("opens").path))
    if [ "$(cat "$1/Contents/kind" 2>/dev/null)" = "up" ]; then cat "$1/Contents/build" > \(Settle.q(mark)); fi
    """, open)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path)
    let script = Settle.update(pid: 2_147_483_646, new: new.path, target: target.path,
                               kept: (kept ?? dir.appendingPathComponent("before")).path, mark: mark,
                               failed: dir.appendingPathComponent("failed").path, build: build, wait: wait)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", script]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = bin.path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
    p.environment = env
    do { try p.run() } catch { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

func settleTests() {
    test("Settle: a copy opened outside Applications goes in over nothing, an older build, or one that never opened") {
        equal(move(there: nil, opened: nil), .install, "nothing there")
        equal(move(there: 80, opened: nil), .install, "build 80 there, which never came up (11 December)")
        equal(move(there: 96, opened: 96), .install, "an older one that works")
        equal(move(there: 100, opened: 96), .install, "this build there, never opened")
        equal(move(there: 105, opened: 100), .install, "a newer one there that never came up")
    }

    test("Settle: a copy opened outside Applications hands over to this build or a newer one that has opened there") {
        equal(move(there: 100, opened: 100), .open)
        equal(move(there: 105, opened: 105), .open)
    }

    test("Settle: the one in Applications stays, and so does a copy told to, the build folder's, or one that can't write there") {
        equal(move(there: 100, opened: 100, here: "/Applications/Woodruff Watch.app"), .stay)
        equal(move(there: 80, opened: nil, here: "/Applications/Woodruff Watch.app"), .stay)
        equal(move(there: 80, opened: nil, stay: true), .stay)
        equal(move(there: nil, opened: nil, dev: true), .stay)
        equal(move(there: 80, opened: nil, writable: false), .stay)
    }

    test("Settle: a newer build is taken, but not the one that didn't open here") {
        check(Settle.takes(101, current: 100, failed: nil))
        check(Settle.takes(102, current: 100, failed: 101), "the one after the one that failed")
        check(!Settle.takes(101, current: 100, failed: 101), "the one that failed")
        check(!Settle.takes(100, current: 100, failed: nil), "the same build")
        check(!Settle.takes(96, current: 100, failed: nil), "an older build")
    }

    test("Settle: a mark is read as its number, or nothing") {
        equal(Settle.number("100\n"), 100)
        equal(Settle.number(" 7 "), 7)
        equal(Settle.number(""), nil)
        equal(Settle.number("build"), nil)
        equal(Settle.number(nil), nil)
    }

    test("Settle: a name with a quote in it is one word for the shell") {
        equal(Settle.q("/a b/it's.app"), "'/a b/it'\\''s.app'")
    }

    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/rsync") else {
        print("not run here (no /usr/bin/rsync): the update itself, under /bin/sh")
        return
    }

    test("Settle update: a build that comes up is kept, with the one before it beside it") {
        scratch { dir in
            let target = dir.appendingPathComponent("Applications/Woodruff Watch.app"), new = dir.appendingPathComponent("new/It's new.app")
            app(target, build: 100, comesUp: true)
            write("old only", target.appendingPathComponent("Contents/gone"))
            app(new, build: 101, comesUp: true)
            equal(update(in: dir, new: new, target: target, build: 101), 0, "the update's ending")
            equal(read(target.appendingPathComponent("Contents/build")), "101", "the build in place")
            check(!FileManager.default.fileExists(atPath: target.appendingPathComponent("Contents/gone").path), "nothing of the old build is left in place")
            equal(read(dir.appendingPathComponent("before/Contents/build")), "100", "the build kept")
            equal(read(dir.appendingPathComponent("opened")), "101", "the mark")
            check(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("failed").path), "nothing is written as failed")
            equal(read(dir.appendingPathComponent("opens")), target.path, "opened once")
        }
    }

    test("Settle update: a build that doesn't come up is taken out, the one before it is put back and opened") {
        scratch { dir in
            let target = dir.appendingPathComponent("Applications/Woodruff Watch.app"), new = dir.appendingPathComponent("new/Woodruff Watch.app")
            app(target, build: 100, comesUp: true)
            app(new, build: 101, comesUp: false)
            write("new only", new.appendingPathComponent("Contents/extra"))
            _ = update(in: dir, new: new, target: target, build: 101)
            equal(read(target.appendingPathComponent("Contents/build")), "100", "the build in place")
            equal(read(target.appendingPathComponent("Contents/kind")), "up", "it is the one that opens")
            check(!FileManager.default.fileExists(atPath: target.appendingPathComponent("Contents/extra").path), "nothing of the failed build is left in place")
            equal(read(dir.appendingPathComponent("failed")), "101", "the build written as failed")
            equal(read(dir.appendingPathComponent("opened")), "100", "the build before came up again")
            equal(read(dir.appendingPathComponent("opens")), target.path + "\n" + target.path, "opened twice: the new one, then the one before")
        }
    }

    test("Settle update: a build that can't be copied in leaves the one before it in place, opened") {
        scratch { dir in
            let target = dir.appendingPathComponent("Applications/Woodruff Watch.app")
            app(target, build: 100, comesUp: true)
            _ = update(in: dir, new: dir.appendingPathComponent("new/not there.app"), target: target, build: 101)
            equal(read(target.appendingPathComponent("Contents/build")), "100", "the build in place")
            equal(read(dir.appendingPathComponent("failed")), "101", "the build written as failed")
            equal(read(dir.appendingPathComponent("opens")), target.path, "opened once: the one before")
        }
    }

    test("Settle update: a build isn't put in when the one before it can't be kept: that one is opened again") {
        scratch { dir in
            let target = dir.appendingPathComponent("Applications/Woodruff Watch.app"), new = dir.appendingPathComponent("new/Woodruff Watch.app")
            app(target, build: 100, comesUp: true)
            write("old only", target.appendingPathComponent("Contents/gone"))
            write("100", dir.appendingPathComponent("opened"))
            app(new, build: 101, comesUp: true)
            // Nowhere to keep it: the folder it would go in is a file.
            write("in the way", dir.appendingPathComponent("full"))
            _ = update(in: dir, new: new, target: target, build: 101, kept: dir.appendingPathComponent("full/before"))
            equal(read(target.appendingPathComponent("Contents/build")), "100", "the build in place")
            equal(read(target.appendingPathComponent("Contents/gone")), "old only", "all of it")
            equal(read(dir.appendingPathComponent("failed")), "101", "the build isn't tried again")
            equal(read(dir.appendingPathComponent("opens")), target.path, "opened once: the one before")
        }
    }

    test("Settle update: a mark left by an older build doesn't pass for the new one's") {
        scratch { dir in
            let target = dir.appendingPathComponent("Applications/Woodruff Watch.app"), new = dir.appendingPathComponent("new/Woodruff Watch.app")
            app(target, build: 100, comesUp: true)
            app(new, build: 101, comesUp: false)
            write("101", dir.appendingPathComponent("opened"))
            _ = update(in: dir, new: new, target: target, build: 101)
            equal(read(target.appendingPathComponent("Contents/build")), "100", "the build in place")
            equal(read(dir.appendingPathComponent("failed")), "101")
        }
    }
}
