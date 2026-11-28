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
        stream()
        PointerLink.start()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in PointerLink.refresh(); sendState(force: false) }
        // The library again now and then, in case the meeting point lost it.
        Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in libraryChanged() }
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

    // MARK: The phone's commands

    /// One open line from the meeting point, each command coming down it as it's sent (no asking again between them):
    /// the trackpad as smooth as the internet allows. When the meeting point can't stream, asking over and over
    /// (`wait`) instead.
    private static var reader: StreamReader?
    private static let streamSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30      // the line says it's alive every ten seconds
        c.timeoutIntervalForResource = 7 * 24 * 3600
        return URLSession(configuration: c, delegate: StreamDelegate.shared, delegateQueue: OperationQueue.main)
    }()

    private static func stream() {
        guard let r = request("/mac/stream") else { return }
        let task = streamSession.dataTask(with: r)
        StreamDelegate.shared.onLine = { line in
            guard let c = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            if failing { Log.note("the phone remote is connected again (stream)"); failing = false }
            if !c.isEmpty { handle(c) }
        }
        StreamDelegate.shared.onEnd = { status, err in
            if status == 404 { Log.note("the meeting point can't stream; asking instead"); wait(); return }
            if !failing { Log.note("the phone remote's stream ended (\(err?.localizedDescription ?? "status \(status)")); again") }
            failing = status != 200
            DispatchQueue.main.asyncAfter(deadline: .now() + (failing ? 5 : 0.5)) { stream() }
        }
        task.resume()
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

    /// This Mac's volume and mute; volume nil when the sound goes somewhere macOS can't turn up or down (HDMI).
    private static var volumeCache: (Int?, Bool, Date) = (nil, false, .distantPast)

    private static func sendState(force: Bool) {
        let p = main?.playerWindow
        if Date().timeIntervalSince(volumeCache.2) > 5 || force { let v = Volume.read(); volumeCache = (v.0, v.1, Date()) }
        var s: [String: Any] = ["muted": volumeCache.1, "pointer": PointerLink.trusted, "helper": PointerLink.answering, "build": Updater.current]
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
        case "volume":
            if volumeCache.0 == nil, let p = p { p.filmVolume += Int(num("by")) } else { Volume.change(Int(num("by"))) }
            sendState(force: true)
        case "setVolume":
            if volumeCache.0 == nil, let p = p { p.filmVolume = Int(num("to")) } else { Volume.set(Int(num("to"))) }
            sendState(force: true)
        case "mute": Volume.toggleMute(); sendState(force: true)
        case "sendLibrary": libraryChanged()
        case "setText":
            Typing.set(c["text"] as? String ?? "")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { sendState(force: true) }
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

    /// Moving the pointer needs Accessibility, given to the pointer helper (it asks for it itself, once).
    private static func trusted() -> Bool {
        if !PointerLink.trusted { PointerLink.send("trusted") }
        return PointerLink.trusted
    }
}

/// Reads the meeting point's stream a line at a time, as it comes.
final class StreamDelegate: NSObject, URLSessionDataDelegate {
    static let shared = StreamDelegate()
    var onLine: (Data) -> Void = { _ in }
    var onEnd: (Int, Error?) -> Void = { _, _ in }
    private var buffer = Data()
    private var status = 0

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        buffer = Data()
        completionHandler(status == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        while let i = buffer.firstIndex(of: 10) {
            let line = buffer.subdata(in: buffer.startIndex..<i)
            buffer.removeSubrange(buffer.startIndex...i)
            if !line.isEmpty { onLine(line) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let s = status
        status = 0
        onEnd(s, error)
    }
}

/// A text box with the focus on this Mac, as the phone's keyboard fills it (as an Apple TV's text boxes bring the
/// iPhone's keyboard up): this app's own (its search), or, with Accessibility allowed, another app's.
enum Typing {
    /// What the phone shows: the box's name and what's in it; nil when nothing is being typed into.
    static func current() -> [String: Any]? {
        if NSApp.isActive, let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isFieldEditor,
           let f = tv.delegate as? NSTextField {
            return ["label": f.placeholderString ?? "", "text": tv.string, "secure": f is NSSecureTextField]
        }
        return PointerLink.focus
    }

    /// The box's text becomes [text].
    static func set(_ text: String) {
        if NSApp.isActive, let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isFieldEditor {
            tv.string = text
            tv.didChangeText()
            return
        }
        PointerLink.send("set " + PointerLink.hex(text))
    }
}

/// This Mac's sound, as its volume keys set it.
enum Volume {
    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err)
    }
    /// nil volume: the sound goes where macOS can't set it (it answers "missing value").
    static func read() -> (Int?, Bool) {
        let d = run("output volume of (get volume settings)")
        let v: Int? = (d == nil || d?.descriptorType == FourCharCode(0x7479_7065) || d?.descriptorType == FourCharCode(0x6d73_6e67)) ? nil : Int(d!.int32Value)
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

/// The pointer and keys, as the phone's trackpad moves them: done by the pointer helper (PointerLink).
enum Pointer {
    static func move(dx: Double, dy: Double) { PointerLink.send("move \(dx) \(dy)") }
    static func click(right: Bool, count: Int) { PointerLink.send("click \(right ? 1 : 0) \(count)") }
    static func press(_ down: Bool) { PointerLink.send("press \(down ? 1 : 0)") }
    static func scroll(dx: Double, dy: Double) { PointerLink.send("scroll \(dx.rounded()) \(dy.rounded())") }

    private static let codes: [String: Int] = ["space": 49, "return": 36, "escape": 53, "left": 123, "right": 124,
                                               "down": 125, "up": 126, "tab": 48, "delete": 51]
    static func key(_ name: String) {
        guard let code = codes[name] else { return }
        PointerLink.send("key \(code)")
    }

    static func type(_ text: String) {
        guard !text.isEmpty else { return }
        PointerLink.send("type " + PointerLink.hex(text))
    }
}
