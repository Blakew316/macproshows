import AppKit

/// The iPhone remote (Woodruff Remote). The phone reaches this Mac two ways. From anywhere, both meet at the Mac
/// Studio (relay/remote.py there, reached through Tailscale Funnel): this Mac keeps one line open to it, down which
/// the phone's commands come as they're sent, and tells it what's playing. On the home network the phone also
/// connects straight to this Mac (Shared/Direct.swift, the port below), which is quicker and needs no internet;
/// the meeting point tells it where. Either way the commands and the state are the same.
///
/// What a command asks of the pointer and the keys goes straight to the helper (ControlLink.swift) from whatever
/// thread it arrived on; everything else is carried out on the main thread.
enum Remote {
    static let base = BuiltIn.get("remote.url")
    static let key = BuiltIn.get("remote.key")
    static weak var main: MainWindow?
    /// Where phones at home connect, when it's free (another port when it isn't: the phone is told which).
    private static let port: UInt16 = 8793
    private static var running = false
    private static var failing = false
    private static var tries = 0
    private static var task: URLSessionDataTask?
    private static var server: DirectServer?
    private static var listening: UInt16 = 0
    private static var lastState = ""
    private static var lastSent = Date.distantPast
    /// The state as last sent, for a phone that connects directly to be told at once (from its own thread).
    private static let guarding = NSLock()
    private static var said: [String: Any] = [:]
    /// The display was dark when last looked (each second), and when it was last lit for the phone. Both under
    /// `guarding`: the phone's commands arrive on threads of their own.
    private static var dark = false
    private static var stirred = 0.0
    /// Woodruff Watch itself is the app in front. Also under `guarding`.
    private static var front = false
    /// Word to the phones connected directly, in order and off the main thread: a phone that has stopped
    /// listening is waited on a moment.
    private static let telling = DispatchQueue(label: "remote tell")
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 40
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    static func start(_ m: MainWindow) {
        guard !Check.on, base != nil, let key = key, !running else { return }
        main = m
        running = true
        Power.start()
        ControlLink.start()
        listen(key)
        stream()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in sendState(force: false); watch() }
        // The library again now and then, in case the meeting point lost it.
        Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in libraryChanged() }
        libraryChanged()
        // Awake again, its screen lit or dark, locked or unlocked: the phone is told at once. After a sleep the
        // line to the meeting point still looks open and isn't: it's made again, and the network looked at.
        let space = NSWorkspace.shared.notificationCenter
        space.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Log.note("this Mac woke")
            Power.look()
            task?.cancel()
            sendState(force: true)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification] {
            space.addObserver(forName: name, object: nil, queue: .main) { _ in sendState(force: true) }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in lookFront() }
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                sendState(force: true)
            }
        }
    }

    private static func request(_ path: String, body: Any? = nil) -> URLRequest? {
        guard let b = base, let k = key, let url = URL(string: b + path) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(k, forHTTPHeaderField: "X-Remote-Key")
        if let body = body, JSONSerialization.isValidJSONObject(body), let data = try? JSONSerialization.data(withJSONObject: body) {
            r.httpMethod = "POST"
            r.httpBody = data
            r.timeoutInterval = 10
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private static func post(_ path: String, _ body: Any) {
        guard let r = request(path, body: body) else { return }
        session.dataTask(with: r).resume()
    }

    // MARK: The line to the meeting point

    /// One open line from the meeting point, each command coming down it as it's sent (no asking again between them):
    /// the trackpad as smooth as the internet allows. Its lines are read on a queue of their own. When the meeting
    /// point can't stream, asking over and over (`wait`) instead.
    private static let streamSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30      // for a meeting point that doesn't say how often it speaks (see `watch`)
        c.timeoutIntervalForResource = 7 * 24 * 3600
        let lines = OperationQueue()
        lines.maxConcurrentOperationCount = 1
        return URLSession(configuration: c, delegate: StreamDelegate.shared, delegateQueue: lines)
    }()

    private static func stream() {
        guard let r = request("/mac/stream") else { return }
        StreamDelegate.shared.onOpen = {
            DispatchQueue.main.async {
                if failing { Log.note("the phone remote is connected again (stream)") }
                failing = false
                tries = 0
                sendState(force: true)
            }
        }
        StreamDelegate.shared.onLine = { line in
            guard let c = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], !c.isEmpty else { return }
            take(c, answer: nil)
        }
        StreamDelegate.shared.onEnd = { status, err in
            DispatchQueue.main.async {
                if status == 404 { Log.note("the meeting point can't stream; asking instead"); wait(); return }
                if !failing { Log.note("the phone remote's stream ended (\(err?.localizedDescription ?? "status \(status)")); again") }
                failing = status != 200
                // Again at once after a line that worked; after one that didn't, a little longer each time.
                let pauses = [0.5, 1, 2, 5]
                let pause = failing ? pauses[min(tries, pauses.count - 1)] : 0.3
                tries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + pause) { stream() }
            }
        }
        let t = streamSession.dataTask(with: r)
        task = t
        t.resume()
    }

    /// The meeting point says how often its line speaks when there's nothing to say (each second). Four of those
    /// missed and the line is dead, whatever it looks like (a router that forgot it, a network changed): it's ended
    /// here and made again, where waiting for macOS to notice takes half a minute or more.
    private static func watch() {
        guard let line = StreamDelegate.shared.quiet, line.beat > 0, line.seconds > max(4, 4 * line.beat) else { return }
        Log.note("the meeting point's line said nothing for \(Int(line.seconds)) s; made again")
        StreamDelegate.shared.forget()
        task?.cancel()
    }

    /// Asks for the phone's commands, over and over.
    private static func wait() {
        guard let r = request("/mac/wait") else { return }
        session.dataTask(with: r) { data, resp, err in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            let list = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? nil
            DispatchQueue.main.async {
                if ok, let list = list {
                    if failing { Log.note("the phone remote is connected again") }
                    failing = false
                    list.forEach { take($0, answer: nil) }
                    wait()
                } else {
                    if !failing { Log.note("the phone remote's meeting point didn't answer (\(err?.localizedDescription ?? "status \((resp as? HTTPURLResponse)?.statusCode ?? 0)")); trying again") }
                    failing = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { wait() }
                }
            }
        }.resume()
    }

    // MARK: The line straight from the phone

    private static func listen(_ key: String) {
        let s = DirectServer(key: Array(key.utf8))
        s.greeting = {
            guarding.lock(); defer { guarding.unlock() }
            return said.isEmpty ? nil : ["state": said]
        }
        s.onCommand = { c, answer in take(c, answer: answer) }
        s.onPhones = { n in Log.note(n == 0 ? "no phone is connected directly now" : "phones connected directly: \(n)") }
        guard let p = s.start(port: port) else { Log.note("couldn't listen for the phone on the home network"); return }
        server = s
        listening = p
        Log.note("listening for the phone on the home network, port \(p)")
    }

    // MARK: What the phone sees

    /// This Mac's volume and mute; volume nil when the sound goes somewhere macOS can't turn up or down (HDMI).
    private static var volumeCache: (Int?, Bool, Date) = (nil, false, .distantPast)

    private static func sendState(force: Bool) {
        let p = main?.playerWindow
        if Date().timeIntervalSince(volumeCache.2) > 5 || force { let v = Volume.read(); volumeCache = (v.0, v.1, Date()) }
        let helper = ControlLink.seen
        let net = Power.network
        // "proto": 2 says this build sends its state every few seconds, so the meeting point knows sooner when it
        // has gone. "pointer": the pointer can be moved; "control": by this build's helper, with all its keys.
        let asleep = Power.displayAsleep
        var s: [String: Any] = ["proto": 2, "build": Updater.current, "muted": volumeCache.1, "helper": helper.answering,
                                "pointer": helper.trusted || helper.old, "control": helper.trusted,
                                "locked": Power.locked, "asleep": asleep, "stayAwake": Power.stayAwake]
        guarding.lock()
        dark = asleep
        guarding.unlock()
        lookFront()
        if let app = NSWorkspace.shared.frontmostApplication?.localizedName { s["app"] = app }
        if !net.cards.isEmpty { s["lan"] = net.cards.map { $0.said } }
        if let wakes = net.wakes { s["womp"] = wakes }
        // (By saying which screens it sees, it also says it can look for them again: "displayWake", below.)
        s["screens"] = Screens.said(Display.seen())
        if listening != 0 { s["direct"] = ["port": Int(listening), "hosts": Lan.hosts(net.cards, name: net.name)] }
        if let v = volumeCache.0 { s["volume"] = v; s["volumeKind"] = "mac" }
        else if let p = p { s["volume"] = p.filmVolume; s["volumeKind"] = "film" }
        if let t = Typing.current() { s["typing"] = t }
        if let p = p {
            s["playing"] = true
            s["title"] = p.title
            s["titleID"] = p.titleKey
            s["pos"] = p.position.rounded()
            s["dur"] = p.length.rounded()
            s["paused"] = p.paused
        } else {
            s["playing"] = false
        }
        let text = (try? JSONSerialization.data(withJSONObject: s, options: .sortedKeys)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // Sent when it changes, and every three seconds so the meeting point knows this Mac is there.
        let changed = text != lastState
        guard force || changed || Date().timeIntervalSince(lastSent) > 3 else { return }
        lastState = text
        lastSent = Date()
        let state = s
        guarding.lock()
        said = state
        guarding.unlock()
        post("/mac/state", state)
        if changed || force, let server = server { telling.async { server.tell(["state": state]) } }
    }

    static func libraryChanged() {
        guard running else { return }
        func item(_ t: Title) -> [String: Any] {
            var d: [String: Any] = ["id": t.id, "kind": t.kind, "title": t.title, "added": t.added]
            if let y = t.year { d["year"] = y }
            if let p = t.poster { d["poster"] = p }
            if let b = t.backdrop { d["backdrop"] = b }
            if let o = t.overview { d["overview"] = o }
            if let f = t.file {
                d["file"] = f
                if let spot = Progress.spot(f) { d["pos"] = spot.pos; d["dur"] = spot.dur }
            }
            return d
        }
        let going: [[String: Any]] = Progress.continueWatching().map { e in
            ["file": e.file, "titleID": e.spot.titleID, "label": e.spot.label, "pos": e.spot.pos, "dur": e.spot.dur]
        }
        post("/mac/library", ["movies": Library.shared.movies.map(item), "shows": Library.shared.shows.map(item), "continue": going])
    }

    // MARK: Commands

    /// A command from a phone, by either way in, on whatever thread it arrived on. What's the helper's alone goes
    /// to it from here; the rest is done on the main thread. [answer] answers the phone that asked, when it
    /// connected directly; nil for one that asked through the meeting point.
    private static func take(_ c: [String: Any], answer: (([String: Any]) -> Void)?) {
        if c["op"] as? String == "ping" {
            // (Through the meeting point: the phone is timing the whole way round. Directly, the line answers.)
            if let phone = c["ws"] as? String { post("/mac/pong", ["ws": phone, "t": c["t"] ?? 0]) }
            return
        }
        if let ending = Commands.ending(c, held: ControlLink.holding) {
            switch Commands.fate(ending, front: inFront) {
            case .passed: break
            case .kept:
                Log.note("a key from the phone wasn't passed on (\(ending)): it would end Woodruff Watch, and the phone's way to this Mac")
                return
            case .closesFilm:
                DispatchQueue.main.async { main?.remoteClosePlayer() }
                return
            }
        }
        if Commands.stirs(c) { stir() }
        if Commands.direct(c) {
            ControlLink.carry(c)
        } else {
            DispatchQueue.main.async { handle(c, answer: answer) }
        }
    }

    /// Whether Woodruff Watch is the app in front: looked at each second and when it comes forward or goes back
    /// (on the main thread).
    private static func lookFront() {
        let active = NSApp.isActive
        guarding.lock()
        front = active
        guarding.unlock()
    }

    /// The same, for the threads the phone's commands arrive on: what's done with a key that would end Woodruff
    /// Watch turns on it (Commands.fate).
    private static var inFront: Bool {
        guarding.lock(); defer { guarding.unlock() }
        return front
    }

    /// The phone touched the pointer or a key: a display that's dark is lit, as a mouse would light it (what the
    /// helper sends doesn't always). Once every few seconds at most: lighting it takes a moment.
    private static func stir() {
        let now = ProcessInfo.processInfo.systemUptime
        guarding.lock()
        let due = dark && now - stirred > 3
        if due { stirred = now }
        guarding.unlock()
        if due { Power.wake() }
    }

    private static func handle(_ c: [String: Any], answer: (([String: Any]) -> Void)?) {
        let op = c["op"] as? String ?? ""
        func num(_ k: String) -> Double {
            let d = (c[k] as? NSNumber)?.doubleValue ?? 0
            return d.isFinite ? d : 0
        }
        func int(_ k: String) -> Int { return Int(max(-1e6, min(1e6, num(k)))) }
        let p = main?.playerWindow
        switch op {
        case "toggle": p?.togglePlay()
        case "seek": if let p = p { p.seek(to: p.position + num("by")) }
        case "seekTo": p?.seek(to: num("pos"))
        case "close": main?.remoteClosePlayer()
        case "fullscreen": p?.toggleFullScreen()
        case "play": if let id = c["id"] as? String { main?.remotePlay(id) }
        case "open": if let id = c["id"] as? String { main?.remoteOpen(id) }
        case "playFile":
            if let f = c["file"] as? String, let t = c["titleID"] as? String {
                main?.remotePlayFile(f, name: c["name"] as? String ?? "", titleID: t, from: c["from"] == nil ? nil : num("from"))
            }
        case "volume": turn(by: int("by"))
        case "setVolume":
            if volumeCache.0 == nil, let p = p { p.filmVolume = int("to") } else { Volume.set(int("to")) }
            sendState(force: true)
        case "mute": Volume.toggleMute(); sendState(force: true)
        case "sendLibrary": libraryChanged()
        // (Not the phone's: asked from the Mac Studio, so a new build needn't wait for the next look.)
        case "update": Updater.look(force: true)
        case "setText":
            Typing.set(c["text"] as? String ?? "")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { sendState(force: true) }
        case "key":
            // Only the keys that are this app's own to carry out come here (Commands.own).
            let name = c["key"] as? String ?? ""
            switch name {
            case "playPause": if let p = p { p.togglePlay() } else { ControlLink.send(["aux 16"]) }
            case "volumeUp": turn(by: 6)
            case "volumeDown": turn(by: -6)
            case "mute": Volume.toggleMute(); sendState(force: true)
            default: if let app = Keys.app(name) { Power.open(app: app) }
            }
        case "unlock":
            // Only into a locked screen's password box: anywhere else, it would be typed where it could be read.
            guard Power.locked, let password = c["password"] as? String, !password.isEmpty else { return }
            Power.wake()
            ControlLink.unlock(password)
        case "wake": Power.wake()
        case "sleep": Power.sleep()
        case "displaySleep": Power.displaySleep()
        case "displayWake":
            Power.wake()
            // (Told to the Mac Studio's log too: when a screen shows nothing, that's where it's read. Nobody logs
            // in here to look.)
            Display.show(note: { Log.tell($0) }) { sendState(force: true) }
        case "lock": Power.lock()
        case "stayAwake": Power.stayAwake = c["on"] as? Bool ?? false; sendState(force: true)
        case "permission": ControlLink.prompt()
        case "energy": Power.showEnergy()
        case "episodes":
            guard let reply = c["reply"] as? String else { return }
            let send: ([String: Any]) -> Void = answer ?? { post("/mac/reply", $0) }
            guard let id = c["id"] as? String, let t = Library.shared.title(id) else { send(["reply": reply, "data": [Any]()]); return }
            Library.shared.episodes(of: t) { eps in
                let list: [[String: Any]] = eps.map { e in
                    var d: [String: Any] = ["file": e.file.id, "label": e.label, "season": e.season,
                                            "name": "\(t.title) · S\(e.season) E\(e.number ?? 1)"]
                    if let n = e.number { d["number"] = n }
                    if let ms = e.file.durationMs { d["dur"] = ms / 1000 }
                    if let spot = Progress.spot(e.file.id) { d["pos"] = spot.pos; d["dur"] = spot.dur }
                    return d
                }
                send(["reply": reply, "data": list])
            }
        default: break
        }
        if ["toggle", "seek", "seekTo", "close", "play", "playFile"].contains(op) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sendState(force: true) }
        }
    }

    /// The sound up or down: this Mac's, or the film's when this Mac's can't be set (HDMI to a TV).
    private static func turn(by: Int) {
        if volumeCache.0 == nil, let p = main?.playerWindow { p.filmVolume += by } else { Volume.change(by) }
        sendState(force: true)
    }
}
