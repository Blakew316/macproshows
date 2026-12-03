import Foundation

// The direct line's two ends. On the home network the phone talks straight to the Mac Pro, with nothing in between
// to wait for: the trackpad is as quick as the Wi-Fi. (From anywhere else, and to wake the Mac Pro, it goes by the
// meeting point on the Mac Studio; the phone's Hub chooses.) What crosses is the same JSON either way: the phone's
// commands ({"op": ...}, or {"batch": [...]} for several), and from the Mac Pro {"state": ...} when it changes and
// the answers to questions. Each end also listens for the other: the phone pings every second and the Mac Pro
// answers, so each knows within seconds when the other has gone, where a bare TCP connection would go on looking
// open for minutes.

private func bytes(_ message: [String: Any]) -> [UInt8]? {
    guard JSONSerialization.isValidJSONObject(message), let data = try? JSONSerialization.data(withJSONObject: message) else { return nil }
    return [UInt8](data)
}

private func message(_ bytes: [UInt8]) -> [String: Any]? {
    return (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any]
}

private func uptime() -> Double { return ProcessInfo.processInfo.systemUptime }

/// The Mac Pro's end: listens on a port and serves each phone that proves it has the remote key, on a thread of its
/// own. `onCommand` and `greeting` are called on those threads, never the main one, and a phone's next command (its
/// pings too) waits until `onCommand` returns: do slow work elsewhere. Set the callbacks and `times` before `start`.
/// The server lasts until `stop`.
final class DirectServer {
    struct Times {
        /// How long a new connection has to prove itself, in seconds.
        var greeting = 3.0
        /// How long a phone may say nothing before it's let go. The phone pings every second.
        var silence = 6.0
    }

    var times = Times()
    /// Each command from a phone, in the order that phone sent them; the closure answers that phone alone.
    var onCommand: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)?
    /// What a phone is told as soon as it's let in (the Mac Pro's state).
    var greeting: (() -> [String: Any]?)?
    /// How many phones are connected, each time that changes, in the order it changed (on a queue of its own).
    var onPhones: ((Int) -> Void)?

    private let key: [UInt8]
    private let limit: Int
    private let lock = NSLock()
    private let calls = DispatchQueue(label: "direct server")
    private var links: [Link] = []
    private var arriving = 0
    private var listener: Socket?
    private var generation = 0

    /// [limit]: how many phones at once. Connections still proving themselves count too, so a flood of them can't
    /// tie up more than that many threads.
    init(key: [UInt8], limit: Int = 8) {
        self.key = key
        self.limit = limit
    }

    var phones: Int { lock.lock(); defer { lock.unlock() }; return links.count }

    private func current(_ g: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return g == generation }

    /// Starts listening on [port], or on a port of the system's choosing when that one is taken. Returns the port,
    /// nil when it couldn't listen at all.
    func start(port: UInt16) -> UInt16? {
        guard let l = Socket.listen(port) ?? (port == 0 ? nil : Socket.listen(0)) else { return nil }
        lock.lock()
        generation += 1
        let g = generation
        listener = l
        lock.unlock()
        Thread.detachNewThread { [weak self] in
            while let me = self, me.current(g) {
                let asked = uptime()
                guard let s = l.accept(timeout: 0.25) else {
                    // A listener in trouble (no descriptors left, say) answers at once: it isn't asked again at once.
                    if uptime() - asked < 0.05 { Thread.sleep(forTimeInterval: 0.05) }
                    continue
                }
                Thread.detachNewThread { [weak self] in
                    if let me = self { me.serve(s, g) } else { s.close() }
                }
            }
            l.close()
        }
        return l.port
    }

    /// Stops listening and ends every phone's line. A connection that arrives as it stops is closed ungreeted.
    func stop() {
        lock.lock()
        generation += 1
        let ending = links
        let l = listener
        listener = nil
        lock.unlock()
        l?.close()
        ending.forEach { $0.close() }
    }

    /// Tells every phone [message].
    func tell(_ message: [String: Any]) {
        guard let data = bytes(message) else { return }
        lock.lock()
        let all = links
        lock.unlock()
        for l in all { _ = l.send(data) }
    }

    /// Queues word of how many phones there are now. Called with the lock held, so the words come in the order
    /// things happened.
    private func countChanged() {
        let n = links.count
        calls.async { [weak self] in self?.onPhones?(n) }
    }

    private func serve(_ s: Socket, _ g: Int) {
        lock.lock()
        let room = g == generation && arriving + links.count < limit
        if room { arriving += 1 }
        lock.unlock()
        guard room else { s.close(); return }
        let greeted = Link.asMac(s, key: key, timeout: times.greeting)
        lock.lock()
        arriving -= 1
        let kept = g == generation ? greeted : nil
        if let line = kept { links.append(line); countChanged() }
        lock.unlock()
        guard let line = kept else { s.close(); return }
        let answer: ([String: Any]) -> Void = { m in
            if let data = bytes(m) { _ = line.send(data) }
        }
        if let first = greeting?() { answer(first) }
        var heard = uptime()
        serving: while current(g) {
            switch line.next(timeout: 0.25) {
            case .ended: break serving
            case .nothing: if uptime() - heard > times.silence { break serving }
            case .message(let raw):
                heard = uptime()
                guard let m = message(raw) else { continue }
                let commands = (m["batch"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? [m]
                for c in commands {
                    if c["op"] as? String == "ping" { answer(["pong": c["t"] ?? 0]) } else { onCommand?(c, answer) }
                }
            }
        }
        line.close()
        lock.lock()
        links.removeAll { $0 === line }
        countChanged()
        lock.unlock()
    }
}

/// The phone's end: keeps a line to the Mac Pro up whenever one can be had, calling the addresses it was given in
/// rounds, again and again. In a round the addresses are called side by side, each a moment after the one before
/// it, and the first to answer as the Mac Pro is the line: one that's slow to come to nothing (a card of the Mac
/// Pro's the phone can't reach, a name that takes seconds to look up) holds nothing up. `onLine` and `onMessage`
/// are called on [callbacks], in the order things happened: every message falls between its line's coming up and
/// going. Set them, `times` and `dial` before `start`.
final class DirectClient {
    struct Times {
        /// How long each address is given to answer, and the greetings to finish, in seconds. An address that
        /// misses the first call is called again by the system a second later and a second after that: it's given
        /// long enough for both.
        var connect = 2.5
        var greeting = 2.0
        /// How long an address has to itself before the next is called as well.
        var stagger = 0.15
        /// How often the Mac Pro is pinged, and how long it may say nothing before the line is taken for dead.
        var ping = 1.0
        var silence = 3.5
        /// How far apart the rounds of tries start, at least: the first figure after a line is lost, the next
        /// after one failed round, and so on; the last from then on. A round that took longer than that (nothing
        /// answered at all: a Mac Pro asleep) is followed by the next at once.
        var retry = [0.5, 1, 2, 3]
    }

    /// One round of tries, while it lasts. Under the client's lock.
    private final class Round {
        /// The first address to answer as the Mac Pro.
        var won: Link?
        /// How many calls are still out.
        var left = 0
        /// The round is over: an answer that comes now comes too late.
        var over = false
    }

    var times = Times()
    /// Makes the connection to an address, given that many seconds (Socket.connect; the tests put slow and dead
    /// addresses in its place). Called on a thread of its own for each address.
    var dial: (String, UInt16, Double) -> Socket? = { Socket.connect($0, $1, timeout: $2) }
    /// What the Mac Pro said (its state, an answer). Not the answers to pings: those are `delay`.
    var onMessage: (([String: Any]) -> Void)?
    /// The line came up (true) or went (false).
    var onLine: ((Bool) -> Void)?

    private let key: [UInt8]
    private let calls: DispatchQueue
    /// Guards everything below, and wakes the pause between tries.
    private let lock = NSCondition()
    private var hosts: [String] = []
    private var port: UInt16 = 0
    private var generation = 0
    private var running = false
    private var link: Link?
    private var measured: Double?
    private var hurried = false
    /// The addresses being called right now ("address:port").
    private var calling = Set<String>()

    init(key: [UInt8], callbacks: DispatchQueue = DispatchQueue(label: "direct client")) {
        self.key = key
        self.calls = callbacks
    }

    /// Whether there's a line to send down right now.
    var up: Bool { lock.lock(); defer { lock.unlock() }; return link != nil }

    /// A ping's round trip as last measured, in seconds; nil while there's no line (or none has come back yet).
    var delay: Double? { lock.lock(); defer { lock.unlock() }; return link == nil ? nil : measured }

    private func current(_ g: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return g == generation }

    /// Where the Mac Pro may be found: addresses or names, the likeliest first (each is called a moment after the
    /// one before it). May be called at any time; a line that's up stays as it is.
    func aim(_ hosts: [String], port: UInt16) {
        lock.lock()
        if (hosts != self.hosts || port != self.port) && link == nil { hurried = true; lock.broadcast() }
        self.hosts = hosts
        self.port = port
        lock.unlock()
    }

    func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }
        running = true
        generation += 1
        let g = generation
        lock.unlock()
        Thread.detachNewThread { self.run(g) }
    }

    /// Ends the line and stops looking for one. `onLine(false)` for a line that was up is queued before this
    /// returns, and nothing more is heard from that line.
    func stop() {
        lock.lock()
        running = false
        generation += 1
        let ending = link
        if ending != nil { lineChanged(nil) }
        lock.broadcast()
        lock.unlock()
        ending?.close()
    }

    /// Tries again now rather than after the pause (the network changed, the app came forward).
    func hurry() {
        lock.lock()
        hurried = true
        lock.broadcast()
        lock.unlock()
    }

    /// The phone has moved to another network: a line made on the old one is dead, whatever it looks like. It's
    /// ended now, not when its silence shows it, and the Mac Pro looked for again at once.
    func again() {
        lock.lock()
        hurried = true
        let ending = link
        lock.broadcast()
        lock.unlock()
        ending?.close()
    }

    /// Sends [message] down the line; false when there's none (or it just failed): the caller sends another way.
    func send(_ message: [String: Any]) -> Bool {
        lock.lock()
        let line = link
        lock.unlock()
        guard let l = line, let data = bytes(message) else { return false }
        return l.send(data)
    }

    /// Takes [line] as the line (nil: there's none now) and queues word of it. Called with the lock held, so the
    /// words come in the order things happened.
    private func lineChanged(_ line: Link?) {
        link = line
        measured = nil
        let up = line != nil
        calls.async { [weak self] in self?.onLine?(up) }
    }

    private func run(_ g: Int) {
        var failures = 0
        while true {
            lock.lock()
            let (hosts, port, wanted) = (self.hosts, self.port, g == generation)
            hurried = false     // whoever asked for a try has this one
            lock.unlock()
            guard wanted else { return }
            let began = uptime()
            let line = port == 0 ? nil : find(hosts, port, g)
            if let line = line { serve(line, g) }
            failures = line == nil ? failures + 1 : 0
            let apart = times.retry.isEmpty ? 1 : times.retry[min(failures, times.retry.count - 1)]
            // (After a failed round, counted from its start: what it took isn't waited over again.)
            pause(line == nil ? apart - (uptime() - began) : apart, g)
        }
    }

    /// One round of tries: the line of the first of [hosts] to answer as the Mac Pro, nil when none does. Over as
    /// soon as one has, or all have failed, or its time is up, or the client is stopped.
    private func find(_ hosts: [String], _ port: UInt16, _ g: Int) -> Link? {
        let round = Round()
        // (A moment over what a call may take: a name can be longer in the looking up, and isn't waited for.)
        let end = uptime() + times.connect + times.greeting + 0.25
        var next = 0, due = 0.0
        lock.lock()
        defer { lock.unlock() }
        while round.won == nil && g == generation {
            let now = uptime()
            // The next address is called when the one before it has had its moment, or at once when none is out.
            if next < hosts.count && (now >= due || round.left == 0) {
                call(hosts[next], port, for: round)
                next += 1
                due = now + times.stagger
                continue
            }
            if (next == hosts.count && round.left == 0) || now >= end { break }
            _ = lock.wait(until: Date(timeIntervalSinceNow: (next < hosts.count ? min(due, end) : end) - now))
        }
        round.over = true
        return round.won
    }

    /// Calls [host] for [round] on a thread of its own; not while the call before it to the same address is still
    /// out (a name that takes many seconds to look up isn't asked for again each round). With the lock held.
    private func call(_ host: String, _ port: UInt16, for round: Round) {
        let address = "\(host):\(port)"
        guard calling.insert(address).inserted else { return }
        round.left += 1
        let (dial, times, key) = (self.dial, self.times, self.key)
        Thread.detachNewThread {
            var made: Link?
            if let s = dial(host, port, times.connect) {
                made = Link.asPhone(s, key: key, timeout: times.greeting)
                if made == nil { s.close() }
            }
            self.lock.lock()
            self.calling.remove(address)
            round.left -= 1
            let first = made != nil && round.won == nil && !round.over
            if first { round.won = made }
            self.lock.broadcast()
            self.lock.unlock()
            // (Second to answer, or too late: the Mac Pro is left with the one line.)
            if !first { made?.close() }
        }
    }

    /// Waits [seconds]; less when hurried, pointed somewhere new, or stopped.
    private func pause(_ seconds: Double, _ g: Int) {
        let end = Date(timeIntervalSinceNow: seconds)
        lock.lock()
        while !hurried && g == generation && lock.wait(until: end) {}
        lock.unlock()
    }

    private func serve(_ line: Link, _ g: Int) {
        lock.lock()
        let wanted = g == generation
        if wanted { lineChanged(line) }
        lock.unlock()
        guard wanted else { line.close(); return }
        var heard = uptime(), pinged = 0.0
        serving: while current(g) {
            if uptime() - pinged >= times.ping {
                pinged = uptime()
                guard let ping = bytes(["op": "ping", "t": pinged]), line.send(ping) else { break serving }
            }
            switch line.next(timeout: min(0.25, times.ping)) {
            case .ended: break serving
            case .nothing: if uptime() - heard > times.silence { break serving }
            case .message(let raw):
                heard = uptime()
                guard let m = message(raw) else { continue }
                lock.lock()
                if link === line {
                    if let sent = (m["pong"] as? NSNumber)?.doubleValue {
                        measured = uptime() - sent
                    } else {
                        calls.async { [weak self] in self?.onMessage?(m) }
                    }
                }
                lock.unlock()
            }
        }
        line.close()
        lock.lock()
        if link === line { lineChanged(nil) }
        lock.unlock()
    }
}
