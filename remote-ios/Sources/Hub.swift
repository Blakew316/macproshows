import Foundation
import SwiftUI

/// How the Mac Pro is reached at the moment, for its sheet: which way, and how long a ping takes to come back.
/// Kept apart from the Hub, so the pages (which watch the Hub) aren't drawn again each time a ping is timed.
final class Reach: ObservableObject {
    @Published fileprivate(set) var way = Way.down
    /// In thousandths of a second; nil when it hasn't been timed.
    @Published fileprivate(set) var delay: Int?
}

/// The Mac Pro, as the phone reaches it. Two ways. From anywhere, through the Mac Studio's meeting point
/// (relay/remote.py there, through Tailscale Funnel): a line kept open to it (MeetingLine.swift), and plain
/// requests while that's down. On the home network, straight to the Mac Pro (Shared/Direct.swift), which is
/// quicker and needs no internet: the Mac Pro says where it listens in its state, and the phone remembers it.
/// The direct line is used whenever it's up; the commands and the state are the same either way.
/// The address and key are built into the app (Remote.plist, from the Mac Studio's keys file; never in the
/// repository).
final class Hub: ObservableObject {
    @Published var online = false
    @Published var reached = true          // the meeting point answered last time
    @Published var state = MacState()
    @Published var library = LibraryList()
    @Published var libraryLoaded = false
    /// A newer build of this app on the Mac Studio, and the address that installs it.
    @Published var update: URL?
    let reach = Reach()

    func checkForUpdate() {
        guard let r = request("/phone/latest") else { return }
        session.dataTask(with: r) { [weak self] data, _, _ in
            guard let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let latest = j["build"] as? Int, let link = (j["install"] as? String).flatMap(URL.init(string:)) else { return }
            let mine = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
            DispatchQueue.main.async { self?.update = latest > mine ? link : nil }
        }.resume()
    }

    func item(_ id: String?) -> Item? {
        guard let id else { return nil }
        return library.movies.first { $0.id == id } ?? library.shows.first { $0.id == id }
    }

    /// What becomes of a command that neither line can take.
    private enum Otherwise {
        /// Nothing: it's only worth saying down a line (what's let go as the app leaves the screen, which the
        /// Mac Pro lets go of by itself a few seconds on).
        case drop
        /// A request to the meeting point.
        case post
        /// The same, and the Mac Pro's state asked for after it.
        case postAndAsk
    }

    private let base: String
    private let key: String
    private var timer: Timer?
    private var flushTimer: Timer?
    private var pending: [[String: Any]] = []
    private var moveX = 0.0, moveY = 0.0, scrollX = 0.0, scrollY = 0.0
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    private var direct: DirectClient?
    private var meeting: MeetingLine?
    /// Everything asked of the direct line is asked here, in order and never on the main thread: a Mac Pro that
    /// has stopped reading is waited on a moment.
    private let sending = DispatchQueue(label: "direct line", qos: .userInteractive)
    private var directUp = false
    /// What the meeting point last said of the Mac Pro: used while the direct line isn't there.
    private var told: (online: Bool, state: MacState?) = (false, nil)
    private var aimed: DirectWay?
    private var asking = false
    private var libraryAsked = 0.0
    /// What the phone holds down on the Mac Pro: a button (the trackpad, dragging) and modifier keys.
    private var pressed = false
    private var held: [String] = []

    init() {
        let d = Bundle.main.url(forResource: "Remote", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }
        base = d?["remote.url"] as? String ?? ""
        key = d?["remote.key"] as? String ?? ""
        guard configured else { return }
        let client = DirectClient(key: Array(key.utf8), callbacks: .main)
        client.onLine = { [weak self] up in self?.directLine(up) }
        client.onMessage = { [weak self] said in
            if let s = MacState.read(said["state"]) { self?.take(s) }
        }
        direct = client
        if let r = request("/phone/ws"), let line = MeetingLine(r, session: session) {
            line.onLive = { [weak self] _ in self?.report() }
            line.onWord = { [weak self] online, state in self?.meetingSaid(online, state) }
            line.onLost = { [weak self] c in
                // A single command is sent again as a request; the trackpad's moves would only arrive late.
                let op = c["op"] as? String ?? ""
                if c["batch"] == nil, op != "ping", op != "hold" { self?.post(c, ask: true) }
            }
            meeting = line
        }
        // Where the Mac Pro was last time, tried at once.
        let kept = UserDefaults.standard
        if let hosts = kept.stringArray(forKey: "direct.hosts") {
            aim(DirectWay(port: kept.integer(forKey: "direct.port"), hosts: hosts))
        }
    }

    var configured: Bool { !base.isEmpty && !key.isEmpty }

    private func uptime() -> Double { return ProcessInfo.processInfo.systemUptime }

    /// The app is in front: both lines are kept up from now, or tried again now when they were already.
    func start() {
        guard configured else { return }
        if let client = direct { sending.async { client.start(); client.hurry() } }
        guard timer == nil else { meeting?.hurry(); return }
        refresh()
        loadLibrary()
        meeting?.start()
        checkForUpdate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        // The trackpad's moves go out 60 times a second, added up between.
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.flush() }
    }

    /// The app has left the screen: what it held on the Mac Pro is let go, and the lines end.
    func stop() {
        guard timer != nil else { return }
        if pressed { pressed = false; deliver(["op": "release"], .drop) }
        hold(mods: [])
        timer?.invalidate(); timer = nil
        flushTimer?.invalidate(); flushTimer = nil
        if let client = direct { sending.async { client.stop() } }
        meeting?.stop()
        report()
    }

    /// Each second while the app is in front.
    private func tick() {
        meeting?.tick()
        // The Mac Pro lets go of what the phone stops speaking of (the phone may have gone, or its word that it
        // let go was lost): what's held is said again each second, the button and the modifier keys each by itself.
        // By request when neither line is up: the moves and keys go that way then, and what they're done with
        // must stay held for them.
        for word in Holding.said(pressed: pressed, mods: held) { deliver(word, .post) }
        // The state is asked for only while neither line is bringing it.
        if !directUp, meeting?.live != true { refresh() }
        report()
    }

    private func report() {
        let way = Way.now(direct: directUp, live: meeting?.live == true, reached: reached)
        if reach.way != way { reach.way = way }
        let seconds = way == .direct ? direct?.delay : way == .meeting ? meeting?.delay : nil
        let ms = seconds.map { max(1, Int(($0 * 1000).rounded())) }
        if reach.delay != ms { reach.delay = ms }
    }

    // MARK: What the Mac Pro says

    /// The Mac Pro's state, by whichever way it came.
    private func take(_ s: MacState) {
        if state != s { state = s }
        aim(s.direct)
    }

    /// Points the direct line where the Mac Pro says it listens, and remembers it for next time.
    private func aim(_ way: DirectWay?) {
        guard let way, way != aimed, (1...65535).contains(way.port), !way.hosts.isEmpty else { return }
        aimed = way
        direct?.aim(Array(way.hosts.prefix(8)), port: UInt16(way.port))
        UserDefaults.standard.set(way.hosts, forKey: "direct.hosts")
        UserDefaults.standard.set(way.port, forKey: "direct.port")
    }

    private func directLine(_ up: Bool) {
        directUp = up
        if up {
            if !online { online = true }
            // (The Mac Pro let go of what was held when the line before this one went.)
            if !held.isEmpty { deliver(["op": "mods", "mods": held], .drop) }
            wantLibrary()
        } else {
            // Back to what the meeting point says of it.
            if let s = told.state { take(s) }
            if online != told.online { online = told.online }
            if meeting?.live != true { refresh() }
        }
        report()
    }

    /// The meeting point's word of the Mac Pro, down its line or in answer to a request. The direct line's is the
    /// Mac Pro's own and newer: while that's up, this is only kept.
    private func meetingSaid(_ on: Bool?, _ said: Any?) {
        if !reached { reached = true }
        if let on { told.online = on }
        if let s = MacState.read(said) { told.state = s }
        guard !directUp else { return }
        if online != told.online { online = told.online }
        if let s = told.state { take(s) }
        wantLibrary()
    }

    func refresh() {
        guard !asking, var r = request("/phone/state") else { return }
        r.timeoutInterval = 6
        asking = true
        session.dataTask(with: r) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            let said = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                if self.reached != ok { self.reached = ok }
                if ok, let said {
                    self.meetingSaid(said["online"] as? Bool, said["state"])
                } else {
                    self.told.online = false
                    if !self.directUp, self.online { self.online = false }
                }
                self.report()
            }
        }.resume()
    }

    func loadLibrary() {
        guard let r = request("/phone/library") else { return }
        libraryAsked = uptime()
        session.dataTask(with: r) { [weak self] data, _, _ in
            guard let data, let l = try? JSONDecoder().decode(LibraryList.self, from: data) else { return }
            DispatchQueue.main.async { self?.library = l; self?.libraryLoaded = true }
        }.resume()
    }

    /// The library again while there's none and the Mac Pro is there (it may only now have sent it), a few
    /// seconds apart at most.
    private func wantLibrary() {
        guard online, library.movies.isEmpty, library.shows.isEmpty, uptime() - libraryAsked > 5 else { return }
        loadLibrary()
    }

    // MARK: Commands

    private func request(_ path: String, body: Any? = nil) -> URLRequest? {
        guard configured, let url = URL(string: base + path) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(key, forHTTPHeaderField: "X-Remote-Key")
        if let body, let data = try? JSONSerialization.data(withJSONObject: body) {
            r.httpMethod = "POST"
            r.httpBody = data
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    /// A command for the Mac Pro.
    func send(_ c: [String: Any]) {
        deliver(c, .postAndAsk)
    }

    /// [c] to the Mac Pro: straight to it when that line's up, else through the meeting point.
    private func deliver(_ c: [String: Any], _ otherwise: Otherwise) {
        guard directUp, let client = direct else { around(c, otherwise); return }
        sending.async { [weak self] in
            if !client.send(c) { DispatchQueue.main.async { self?.around(c, otherwise) } }
        }
    }

    /// Through the meeting point: down its open line, or as a request when that's down.
    private func around(_ c: [String: Any], _ otherwise: Otherwise) {
        if meeting?.send(c) == true || otherwise == .drop { return }
        post(c, ask: otherwise == .postAndAsk)
    }

    private func post(_ c: [String: Any], ask: Bool) {
        guard let r = request("/phone/cmd", body: c) else { return }
        session.dataTask(with: r) { [weak self] _, _, _ in
            guard ask else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() }
        }.resume()
    }

    func episodes(_ show: Item, _ done: @escaping ([EpisodeItem]?) -> Void) {
        guard var r = request("/phone/ask", body: ["op": "episodes", "id": show.id]) else { done(nil); return }
        r.timeoutInterval = 20
        session.dataTask(with: r) { data, _, _ in
            let list = data.flatMap { try? JSONDecoder().decode([EpisodeItem].self, from: $0) }
            DispatchQueue.main.async { done(list) }
        }.resume()
    }

    /// The modifier keys kept down on the Mac Pro from now on, as it names them; none lets them go.
    func hold(mods: [String]) {
        guard mods != held else { return }
        held = mods
        deliver(["op": "mods", "mods": mods], .post)
    }

    /// Unlocks the Mac Pro with [password]: typed at its locked screen, and nowhere else. It goes straight to the
    /// Mac Pro at home, else through the meeting point, and is kept nowhere.
    func unlock(_ password: String) {
        deliver(["op": "unlock", "password": password], .post)
    }

    /// Wakes a Mac Pro that's asleep: the Mac Studio calls it on the home network, which a Mac set to wake for
    /// network access hears. [done]: whether a call went out.
    func wake(_ done: @escaping (Bool) -> Void) {
        guard var r = request("/phone/wake", body: [String: Any]()) else { done(false); return }
        r.timeoutInterval = 8
        session.dataTask(with: r) { data, _, _ in
            let said = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let sent = (said?["sent"] as? NSNumber)?.intValue ?? 0
            DispatchQueue.main.async { done(sent > 0) }
        }.resume()
    }

    // MARK: The trackpad: moves and scrolls added up and sent sixty times a second; clicks in their place among them.

    func move(_ dx: Double, _ dy: Double) { moveX += dx; moveY += dy }
    func scroll(_ dx: Double, _ dy: Double) { scrollX += dx; scrollY += dy }
    func pointer(_ c: [String: Any]) {
        switch c["op"] as? String ?? "" {
        case "press": pressed = true
        case "release": pressed = false
        default: break
        }
        takeMoves()
        pending.append(c)
        flush()
    }

    private func takeMoves() {
        if abs(moveX) >= 0.5 || abs(moveY) >= 0.5 {
            pending.append(["op": "move", "dx": moveX.rounded(), "dy": moveY.rounded()])
            moveX -= moveX.rounded(); moveY -= moveY.rounded()
        }
        if abs(scrollX) >= 1 || abs(scrollY) >= 1 {
            pending.append(["op": "scroll", "dx": scrollX.rounded(), "dy": scrollY.rounded()])
            scrollX -= scrollX.rounded(); scrollY -= scrollY.rounded()
        }
    }

    private func flush() {
        takeMoves()
        guard !pending.isEmpty else { return }
        let batch: [String: Any] = ["batch": pending]
        pending = []
        deliver(batch, .post)
    }
}
