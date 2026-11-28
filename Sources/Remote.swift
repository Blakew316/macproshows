import AppKit
import ApplicationServices

/// The iPhone remote (Woodruff Remote), from anywhere: both meet at the Mac Studio (relay/remote.py there, reached
/// through Tailscale Funnel), so it works whether or not this Mac and the phone are on the home network. This asks
/// for the phone's commands (waiting up to 25 seconds at a time), carries them out, and says what's playing; it hands
/// the phone the library to browse.
enum Remote {
    static let base = BuiltIn.get("remote.url")
    static let key = BuiltIn.get("remote.key")
    static weak var main: MainWindow?
    private static var running = false
    private static var failing = false
    private static var lastState = ""
    private static var lastSent = Date.distantPast
    private static var askedTrust = false
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 40
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    static func start(_ m: MainWindow) {
        guard !Check.on, base != nil, key != nil, !running else { return }
        main = m
        running = true
        wait()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in sendState(force: false) }
        libraryChanged()
    }

    private static func request(_ path: String, body: Any? = nil) -> URLRequest? {
        guard let b = base, let k = key, let url = URL(string: b + path) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(k, forHTTPHeaderField: "X-Remote-Key")
        if let body = body, let data = try? JSONSerialization.data(withJSONObject: body) {
            r.httpMethod = "POST"
            r.httpBody = data
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private static func post(_ path: String, _ body: Any) {
        guard let r = request(path, body: body) else { return }
        session.dataTask(with: r).resume()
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
                    list.forEach(handle)
                    wait()
                } else {
                    if !failing { Log.note("the phone remote's meeting point didn't answer (\(err?.localizedDescription ?? "status \((resp as? HTTPURLResponse)?.statusCode ?? 0)")); trying again") }
                    failing = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { wait() }
                }
            }
        }.resume()
    }

    // MARK: What the phone sees

    private static var volumeCache: (Int, Bool, Date) = (0, false, .distantPast)

    private static func sendState(force: Bool) {
        let p = main?.playerWindow
        if Date().timeIntervalSince(volumeCache.2) > 5 || force { let v = Volume.read(); volumeCache = (v.0, v.1, Date()) }
        var s: [String: Any] = ["volume": volumeCache.0, "muted": volumeCache.1, "pointer": AXIsProcessTrusted(), "build": Updater.current]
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
        // Sent when it changes, and every fifteen seconds so the phone knows this Mac is there.
        guard force || text != lastState || Date().timeIntervalSince(lastSent) > 15 else { return }
        lastState = text
        lastSent = Date()
        post("/mac/state", s)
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

    private static func handle(_ c: [String: Any]) {
        let op = c["op"] as? String ?? ""
        func num(_ k: String) -> Double { return (c[k] as? NSNumber)?.doubleValue ?? 0 }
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
        case "volume": Volume.change(Int(num("by"))); sendState(force: true)
        case "setVolume": Volume.set(Int(num("to"))); sendState(force: true)
        case "mute": Volume.toggleMute(); sendState(force: true)
        case "move", "click", "press", "release", "scroll", "key", "type":
            guard trusted() else { return }
            switch op {
            case "move": Pointer.move(dx: num("dx"), dy: num("dy"))
            case "click": Pointer.click(right: c["right"] as? Bool ?? false, count: max(1, Int(num("count"))))
            case "press": Pointer.press(true)
            case "release": Pointer.press(false)
            case "scroll": Pointer.scroll(dx: num("dx"), dy: num("dy"))
            case "key": Pointer.key(c["key"] as? String ?? "")
            default: Pointer.type(c["text"] as? String ?? "")
            }
        case "episodes":
            guard let reply = c["reply"] as? String else { return }
            guard let id = c["id"] as? String, let t = Library.shared.title(id) else { post("/mac/reply", ["reply": reply, "data": []]); return }
            Library.shared.episodes(of: t) { eps in
                let list: [[String: Any]] = eps.map { e in
                    var d: [String: Any] = ["file": e.file.id, "label": e.label, "season": e.season,
                                            "name": "\(t.title) · S\(e.season) E\(e.number ?? 1)"]
                    if let n = e.number { d["number"] = n }
                    if let ms = e.file.durationMs { d["dur"] = ms / 1000 }
                    if let spot = Progress.spot(e.file.id) { d["pos"] = spot.pos; d["dur"] = spot.dur }
                    return d
                }
                post("/mac/reply", ["reply": reply, "data": list])
            }
        default: break
        }
        if ["toggle", "seek", "seekTo", "close", "play", "playFile"].contains(op) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sendState(force: true) }
        }
    }

    /// Moving the pointer needs this Mac's permission (Security & Privacy > Accessibility): asked for once.
    private static func trusted() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !askedTrust {
            askedTrust = true
            Log.note("the phone's trackpad needs Accessibility permission; asking")
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        return false
    }
}

/// This Mac's sound, as its volume keys set it.
enum Volume {
    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err)
    }
    static func read() -> (Int, Bool) {
        let v = Int(run("output volume of (get volume settings)")?.int32Value ?? 0)
        let m = run("output muted of (get volume settings)")?.booleanValue ?? false
        return (v, m)
    }
    static func change(_ by: Int) {
        _ = run("set volume output volume ((output volume of (get volume settings)) + \(by))")
        if by > 0 { _ = run("set volume without output muted") }
    }
    static func set(_ to: Int) { _ = run("set volume output volume \(max(0, min(100, to)))") }
    static func toggleMute() { _ = run("set volume output muted (not (output muted of (get volume settings)))") }
}

/// The pointer and keys, as the phone's trackpad moves them.
enum Pointer {
    private static var held = false

    private static var location: CGPoint { return CGEvent(source: nil)?.location ?? .zero }

    /// Every screen, in the pointer's coordinates (top left of the main screen at 0,0).
    private static var area: CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.reduce(CGRect.null) { r, s in
            r.union(CGRect(x: s.frame.minX, y: mainHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height))
        }
    }

    static func move(dx: Double, dy: Double) {
        let a = area
        var p = location
        p.x = min(max(a.minX, p.x + CGFloat(dx)), a.maxX - 1)
        p.y = min(max(a.minY, p.y + CGFloat(dy)), a.maxY - 1)
        CGEvent(mouseEventSource: nil, mouseType: held ? .leftMouseDragged : .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func click(right: Bool, count: Int) {
        let p = location
        let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        // [count] 2: the second click of a double click (the first came as its own click).
        for type in [down, up] {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)
            e?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
            e?.post(tap: .cghidEventTap)
        }
    }

    static func press(_ down: Bool) {
        held = down
        CGEvent(mouseEventSource: nil, mouseType: down ? .leftMouseDown : .leftMouseUp, mouseCursorPosition: location, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func scroll(dx: Double, dy: Double) {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?.post(tap: .cghidEventTap)
    }

    private static let codes: [String: CGKeyCode] = ["space": 49, "return": 36, "escape": 53, "left": 123, "right": 124,
                                                    "down": 125, "up": 126, "tab": 48, "delete": 51]
    static func key(_ name: String) {
        guard let code = codes[name] else { return }
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap) }
    }

    static func type(_ text: String) {
        for ch in text.utf16 {
            var c = ch
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                e?.post(tap: .cghidEventTap)
            }
        }
    }
}
