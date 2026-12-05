import Foundation

/// Woodruff Watch Control (control/): the small app that moves the pointer and strikes keys for the phone, and
/// reads and fills other apps' text boxes. macOS's Accessibility permission is given to it once and kept, because
/// it's installed again only when its own code changes (Woodruff Watch itself changes with every update, and
/// would lose the permission each time). It's put in ~/Library/Application Support/Woodruff Watch, started by
/// itself (so the permission is its own), and talked to through a socket there (HelperLine.swift).
///
/// A Mac Pro that had the app before this helper has the one before it, Woodruff Watch Pointer, with the
/// permission already given. The phone is that Mac's only mouse, so the new helper can't simply take the old
/// one's place: nothing would be left to click its permission with. So the old one is left where it is and goes on
/// moving the pointer (it knows no modifier or media keys: those are tried with the new one all the same) until
/// the new one has its permission; then the old one is stopped and removed.
///
/// Commands are never held back for want of the permission: only macOS knows what it will let through. They go
/// in the order they came, on a queue of their own, never the main thread's (a film playing keeps that busy).
enum ControlLink {
    /// What's known of the helpers, as last looked (each second).
    struct Seen {
        /// This build's helper answered.
        var answering = false
        /// It has the Accessibility permission.
        var trusted = false
        /// The helper before it is running with the permission, while this build's hasn't it.
        var old = false
        /// The text box with the focus on this Mac, in whatever app.
        var box: Commands.Field?
    }

    private static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Woodruff Watch")
    private static let installed = dir.appendingPathComponent("Woodruff Watch Control.app")
    private static let before = dir.appendingPathComponent("Woodruff Watch Pointer.app")
    private static let program = installed.path + "/Contents/MacOS/Control"
    private static let programBefore = before.path + "/Contents/MacOS/Pointer"

    /// Commands, in the order they came.
    private static let queue = DispatchQueue(label: "control", qos: .userInteractive)
    /// The look at the helpers each second, which may wait on them: never in the commands' way.
    private static let looking = DispatchQueue(label: "control look", qos: .utility)
    // The helper answers on a connection of its own, so an answer is never waited for in front of a command. The
    // one before it takes one connection at a time: its commands and its answers share it (on `queue`).
    private static let commands = HelperLine(path: dir.appendingPathComponent("control.sock").path)
    private static let asks = HelperLine(path: dir.appendingPathComponent("control.sock").path)
    private static let old = HelperLine(path: dir.appendingPathComponent("pointer.sock").path)

    private static let guarding = NSLock()
    private static var known = Seen()
    /// The modifier keys the phone has left held, as flags, and how many of its commands naming them have come
    /// but not had their turn on `queue` yet. Both under `guarding`.
    private static var keyed: UInt = 0
    private static var waiting = 0
    // On `queue`:
    private static var held = Commands.Held()
    private static var lastCommand = 0.0
    // On `looking`:
    private static var timer: DispatchSourceTimer?
    private static var ticks = 0
    private static var launched = 0.0
    private static var launchedBefore = 0.0
    private static var restarted = 0.0
    /// Until when a helper without its permission is started again often (the permission is being given).
    private static var eager = 0.0

    static var seen: Seen {
        guarding.lock(); defer { guarding.unlock() }
        return known
    }

    /// The modifier keys the phone has left held on this Mac, as flags: every key it strikes is struck with them
    /// too, whatever the command for that key says. Known as soon as the phone's word of them arrives, so the
    /// command that comes after it can be judged by it (Remote.swift).
    static var holding: UInt {
        guarding.lock(); defer { guarding.unlock() }
        return keyed
    }

    private static func clock() -> Double { return ProcessInfo.processInfo.systemUptime }

    /// Put in place (when this build's differs from the one there), started, and looked at each second from now.
    static func start() {
        looking.async {
            install()
            // A helper the app before this one left running (an update, a restart) may still hold what that
            // one's phone held, which this one knows nothing of. It starts with nothing held.
            queue.async {
                commands.send(["reset"])
                if FileManager.default.fileExists(atPath: before.path) { old.send(["press 0"]) }
            }
            restarted = clock()
            eager = clock() + 600
            let t = DispatchSource.makeTimerSource(queue: looking)
            t.schedule(deadline: .now(), repeating: 1.0)
            t.setEventHandler { look() }
            t.resume()
            timer = t
        }
    }

    // MARK: Commands

    /// One of the phone's commands for the pointer or the keys (Commands.swift), from any thread. One that has
    /// waited over a second (a helper that had stopped answering) is dropped, never done late, unless it lets go
    /// of something.
    static func carry(_ c: [String: Any]) {
        let now = seen
        let way = Commands.route(c, trusted: now.trusted, old: now.old)
        let asked = clock()
        let op = c["op"] as? String ?? ""
        if op == "mods" {
            guarding.lock()
            keyed = Keys.flags(c["mods"])
            waiting += 1
            guarding.unlock()
        }
        queue.async {
            held.note(c, at: clock())
            if op == "mods" {
                guarding.lock()
                waiting -= 1
                guarding.unlock()
            }
            lastCommand = clock()
            if clock() - asked > 1, op != "release", op != "mods" { return }
            (way.old ? old : commands).send(way.lines)
        }
    }

    /// Lines for this build's helper, as they are.
    static func send(_ lines: [String]) {
        queue.async { commands.send(lines) }
    }

    /// The focused box's text becomes [text], by whichever helper has the permission.
    static func fill(_ text: String) {
        let now = seen
        queue.async { (!now.trusted && now.old ? old : commands).send(["set " + Commands.hex(text)]) }
    }

    /// Unlocks the Mac with [password]: everything held let go and the screen nudged, then, a moment later when
    /// the password box is there, the password typed a key at a time (no faster than a lock screen keeps up
    /// with) and Return. Nothing is typed if the screen turns out not to be locked: the password would go
    /// wherever the keyboard's focus is. [password] is never written anywhere.
    static func unlock(_ password: String) {
        let now = seen
        let viaOld = !now.trusted && now.old
        queue.async {
            let line = viaOld ? old : commands
            held.clear()
            released()
            lastCommand = clock()
            line.send((viaOld ? ["press 0"] : ["reset"]) + ["move 1 0", "move -1 0"])
            Thread.sleep(forTimeInterval: 1)
            guard Power.locked else { return }
            for key in viaOld ? Commands.oldUnlock(password) : Commands.unlock(password) {
                line.send([key])
                Thread.sleep(forTimeInterval: 0.012)
            }
        }
    }

    /// Has macOS offer the helper its permission (its own dialog, on this Mac's screen) and shows where it's
    /// given. For a while after, the helper is started again often: on this macOS a permission given while it
    /// runs only takes when it next starts.
    static func prompt() {
        looking.async { eager = clock() + 600 }
        send(["prompt"])
        Power.showAccessibility()
    }

    // MARK: The helpers themselves

    private static func version(_ app: URL) -> String? {
        return NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    private static func install() {
        guard let bundled = Bundle.main.url(forResource: "Woodruff Watch Control", withExtension: "app"),
              let want = version(bundled), version(installed) != want else { return }
        Log.note("installing the helper \(want)")
        // The one there stops first (it would keep the socket).
        stop(program)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: installed)
        do { try FileManager.default.copyItem(at: bundled, to: installed) } catch { Log.note("couldn't install the helper: \(error.localizedDescription)") }
    }

    /// Started in the background, nothing of it shown.
    private static func open(_ app: URL) {
        Power.run("/usr/bin/open", ["-g", "-j", app.path], wait: true)
    }

    /// Stopped (it lets go of what it holds first), and given a moment to be gone: started again any sooner,
    /// macOS takes it for still running and starts nothing.
    private static func stop(_ program: String) {
        Power.run("/usr/bin/pkill", ["-f", program], wait: true)
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// The look, each second (on `looking`): what the helpers say of themselves, and what follows from it.
    private static func look() {
        ticks += 1
        var now = Seen()
        if let state = asks.ask("state", timeout: 1).flatMap(Commands.state) {
            now.answering = true
            now.trusted = state.trusted
            now.box = state.box
        } else if clock() - launched > 5 {
            launched = clock()
            open(installed)
        }
        let haveBefore = FileManager.default.fileExists(atPath: before.path)
        if haveBefore, !now.trusted {
            now.old = ticks % 3 == 1 ? askBefore() : seen.old
            // (Not at the locked screen: it waits on whatever has the focus, and the locked screen doesn't answer.)
            if now.old, !Power.locked {
                now.box = queue.sync { old.ask("focus", timeout: 1) }.flatMap { Commands.state("1 " + $0) }?.box
            }
        }
        guarding.lock()
        known = now
        guarding.unlock()

        let idle = queue.sync { !held.any && clock() - lastCommand > 5 }
        if haveBefore, now.trusted, idle { retire() }
        if now.answering, !now.trusted {
            askOnce()
            if idle, clock() - restarted > (clock() < eager ? 20 : 300) {
                restarted = clock()
                launched = clock()
                stop(program)
                open(installed)
            }
        }
        letGo()
    }

    /// Whether the helper before this one is there with its permission. It's started only when it has been seen
    /// with it: started without, it would ask for a permission nobody means to give it now.
    private static func askBefore() -> Bool {
        let said = queue.sync { old.ask("trusted", timeout: 1) }
        if let said = said {
            UserDefaults.standard.set(said == "1", forKey: "pointer.trusted")
        } else if UserDefaults.standard.bool(forKey: "pointer.trusted"), clock() - launchedBefore > 20 {
            launchedBefore = clock()
            open(before)
        }
        return said == "1"
    }

    /// The permission asked for, once for each helper installed (macOS's dialog, on this Mac's screen).
    private static func askOnce() {
        guard let now = version(installed), UserDefaults.standard.string(forKey: "control.asked") != now else { return }
        UserDefaults.standard.set(now, forKey: "control.asked")
        Log.note("asking for the helper's Accessibility permission")
        send(["prompt"])
    }

    /// This build's helper has its permission: the one before it is stopped and removed.
    private static func retire() {
        Log.note("the helper has its permission; the pointer helper before it is removed")
        stop(programBefore)
        queue.sync { old.close() }
        try? FileManager.default.removeItem(at: before)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("pointer.sock"))
        UserDefaults.standard.removeObject(forKey: "pointer.trusted")
    }

    /// What the phone has stopped saying it holds is let go (Commands.Held says what, and after how long): the
    /// phone has gone (out of range, its app closed), or its word that it let go was lost on the way, and the
    /// Mac would be left dragging, or with every key a shortcut. A phone that means to go on holding says so each
    /// second, the button ({"op": "hold"}) and the modifier keys ({"op": "mods"}) each by itself.
    private static func letGo() {
        queue.async {
            let gone = held.lapsed(at: clock())
            guard gone.buttons || gone.mods else { return }
            if gone.mods { released() }
            let what = [gone.buttons ? "the button" : nil, gone.mods ? "the modifier keys" : nil].compactMap { $0 }
            Log.note("the phone stopped saying it holds \(what.joined(separator: " and ")); let go")
            commands.send(Commands.letGo(buttons: gone.buttons, mods: gone.mods))
            if gone.buttons, seen.old { old.send(["press 0"]) }
        }
    }

    /// The modifier keys were let go here (on `queue`), by no command of the phone's. `holding` says so, unless
    /// a command naming them is on its way to `queue`: that one is newer, and what it says stands.
    private static func released() {
        guarding.lock()
        if waiting == 0 { keyed = 0 }
        guarding.unlock()
    }
}
