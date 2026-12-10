import Foundation

/// The system's `bind`, named from outside the class: inside it, in the app, `bind` is AppKit's (every NSObject has
/// one, for Cocoa bindings), and the app didn't compile. (The door's own test is built without AppKit and never saw it.)
private func bindSocket(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ size: socklen_t) -> Int32 {
    return bind(fd, address, size)
}

/// The way a film comes from Google Drive. The player asks this Mac, on a line nothing but this Mac can reach
/// (127.0.0.1, a path only this app knows), and this asks Google in bounded pieces (DrivePieces says why: asked
/// "from here to the end", a few starts and skips used a film's daily allowance up for the whole family).
///
/// Google is asked for each part of a film once. Apple's player doesn't read a film in one go: it takes about ten
/// megabytes, hangs up, and asks again from where it was a moment later. So a piece isn't tied to the request it
/// was fetched for: it is kept here (three to a film, 64 MB each at most) and the player's next request reads on
/// from it. Asked for afresh at every request, Google was asked for two and a half times what the player took
/// (Tests/door), and twice a second.
///
/// What else that settles:
/// - Each piece goes to Google with whatever sign-in is good at that moment, so a film no longer carries the one it
///   was opened with: it ran out up to an hour in, and the film stood still.
/// - A piece Google's line dropped part-way is asked for again at once from where it stopped, on a line the player
///   never sees fail. (Left to itself the player waited half a minute before asking again.)
/// - Google's answer is read: when it won't send the film (its daily limit, nobody signed in), the film's window
///   is told, and says so. Apple's player shows none of that: it stands still and calls itself ready.
///
/// - Only the film's own reader is answered (`headers`). Apple's player has a second reader, which sends nothing
///   the film was opened with. Straight at Google it got nowhere, having no sign-in, and nothing was missed. Here,
///   where the sign-in is added for it, it read the whole film a second time, 64 KB at a request and a hundred
///   requests a second (Tests/door counted them: 1,706 of the player's 1,713 requests in twelve seconds). So it is
///   turned away as Google turned it away, and Google never hears of it.
///
/// - When the player is left short it asks for the film in 64 KB blocks, hundreds of them. The ones inside a piece
///   that's kept or on its way are answered from it; Google isn't asked for each.
final class DriveDoor: NSObject, URLSessionDataDelegate {
    static let shared = DriveDoor()

    /// Posted on the main thread when Google won't send a film: "file", "word" (DrivePieces.Word's), "said".
    static let heard = Notification.Name("DriveDoorHeard")

    /// Where a film's bytes are asked for (a stand-in in the test).
    var source: (String) -> URL = { URL(string: "https://www.googleapis.com/drive/v3/files/\($0)?alt=media&supportsAllDrives=true")! }
    /// A Google sign-in for the next piece ([again]: the last one was turned down, so a new one). Called on the
    /// door's own threads, never the main one; nil when there's none to be had.
    var signIn: (_ again: Bool) -> String? = { _ in nil }
    /// Whether anybody is signed in (told apart from Google not being reachable).
    var signedIn: () -> Bool = { true }
    /// Every request to Google and what came of it, for the test.
    var watch: ((String) -> Void)?

    private let lock = NSLock()
    private var listener: Int32 = -1
    private var port: UInt16 = 0
    private let key = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let mark = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private static let markName = "X-Woodruff-Film"
    private var known: [String: (size: Int64, type: String)] = [:]
    private var held: [String: Date] = [:]
    private var tallies: [String: DrivePieces.Tally] = [:]
    private var pulls: [Int: Pull] = [:]
    private var pieces: [String: [Piece]] = [:]
    /// Where each film's last small request ended: one that starts there is the same read carrying on.
    private var runs: [String: Int64] = [:]
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 900
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// How long a film Google won't send today is left alone before Google is asked again.
    static let holdFor: TimeInterval = 300
    /// How many pieces of a film are kept: the one being read, and two more (the one before it; another place the
    /// player reads from as well, as in a film whose index is at its end).
    static let keeps = 3
    /// A request for no more than this, at a place nothing is kept of, is asked of Google as it is (the film's
    /// first two bytes, a look at its index). Not the next one straight after it, though: that is a read in small
    /// blocks, and gets a piece like any other read.
    static let small: Int64 = 1 << 20

    // MARK: For the film's window

    /// Where the player asks for [file]; nil when this Mac couldn't open the line.
    func url(for file: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        if listener < 0 && !open() { return nil }
        return URL(string: "http://127.0.0.1:\(port)/\(key)/\(file)")
    }

    /// What the film is opened with ("AVURLAssetHTTPHeaderFieldsKey"), so its own reader's requests carry it: a
    /// request without it is turned away.
    var headers: [String: String] { return [DriveDoor.markName: mark] }

    /// What was asked of Google for [file] since this was last read.
    func tally(_ file: String) -> DrivePieces.Tally {
        lock.lock(); defer { lock.unlock() }
        let t = tallies[file] ?? DrivePieces.Tally()
        tallies[file] = nil
        return t
    }

    /// Google is asked for [file] again at the next request (the family asked for it again).
    func letGo(_ file: String) {
        lock.lock(); held[file] = nil; lock.unlock()
    }

    /// [file]'s window has closed: nothing of it is kept, and what was still on its way from Google is let go.
    func shut(_ file: String) {
        lock.lock()
        let idle = (pieces[file] ?? []).filter { $0.readers <= 0 }
        pieces[file] = nil
        runs[file] = nil
        lock.unlock()
        // (One the player still reads is let go when it's done with it: `release`.)
        idle.forEach { $0.drop() }
    }

    // MARK: The line the player asks on

    private func open() -> Bool {
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = 0
        a.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bindSocket(fd, $0, size) } }
        guard bound == 0, listen(fd, 16) == 0 else { close(fd); return false }
        var got = sockaddr_in()
        var len = size
        let named = withUnsafeMutablePointer(to: &got) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        guard named == 0 else { close(fd); return false }
        port = UInt16(bigEndian: got.sin_port)
        listener = fd
        // (Made here, once, before any of the door's threads asks for it.)
        _ = session
        Thread.detachNewThread { [weak self] in self?.accepting(fd) }
        return true
    }

    private func accepting(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                break
            }
            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [weak self] in
                self?.serve(c)
                close(c)
            }
        }
        // The line failed: opened afresh at the next film.
        lock.lock()
        if listener == fd { listener = -1 }
        lock.unlock()
        close(fd)
    }

    /// One request of the player's, start to end.
    private func serve(_ c: Int32) {
        var t = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        guard let text = readHead(c), let req = DrivePieces.request(text) else { _ = write(c, DrivePieces.refusal(400)); return }
        watch?("the player asked: " + text.replacingOccurrences(of: "\r\n", with: " | "))
        let parts = req.path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0] == key, DrivePieces.isID(parts[1]), req.method == "GET" || req.method == "HEAD" else {
            _ = write(c, DrivePieces.refusal(404)); return
        }
        // Not the film's own reader: answered as Google answered it (no sign-in, so no film), and Google isn't asked.
        guard req.headers[DriveDoor.markName.lowercased()] == mark else {
            watch?("turned away, not the film's own reader: \(req.range ?? "no range")")
            _ = write(c, DrivePieces.refusal(401)); return
        }
        let file = parts[1]
        let asked = DrivePieces.asked(req.range)
        guard asked != .bad else { _ = write(c, DrivePieces.refusal(416)); return }
        // Google said it won't send this film today: it isn't asked again for a few minutes, however often the
        // player asks (four times at once, when it's turned down).
        lock.lock()
        let waits = held[file].map { $0 > Date() } ?? false
        var info = known[file]
        lock.unlock()
        guard !waits else { _ = write(c, DrivePieces.refusal(503)); return }
        let ranged = req.range != nil
        var headSent = false
        var at: Int64 = 0
        var last: Int64?
        // What's known once Google has answered: the file's size, so where this request ends. False: nothing of
        // what was asked is there, or the player has gone.
        func opened(_ size: Int64, _ type: String) -> Bool {
            info = (size, type)
            guard !headSent else { return true }
            guard let s = DrivePieces.span(asked, size: size) else {
                headSent = true
                _ = write(c, DrivePieces.refusal(416, size: size))
                return false
            }
            last = s.last
            headSent = true
            guard write(c, DrivePieces.head(first: s.first, last: s.last, size: size, type: type, ranged: ranged)) else { return false }
            return req.method != "HEAD"
        }
        // A piece that never came, or not all of it.
        func ended(_ how: Outcome) {
            switch how {
            case .stopped(let word, let said):
                if !headSent { _ = write(c, DrivePieces.refusal(word == .gone ? 404 : 503)) }
                tell(file, word, said)
            case .past:
                if !headSent { _ = write(c, DrivePieces.refusal(416, size: info?.size)) }
            case .left, .sent: break
            }
        }
        // The size first where the request can't be placed without it (the file's last bytes, its head alone):
        // one byte is asked for, and Google's answer names the size.
        var needsSize = req.method == "HEAD"
        if case .last = asked { needsSize = true }
        if info == nil && needsSize {
            let p = piece(file, at: 0, previous: 0, last: 0)
            let found = read(p, at: 0, most: 1, for: c)
            release(p)
            switch found {
            case .bytes(_, let i): info = i
            case .ended(let how): ended(how); return
            case .whole, .gone: return
            }
        }
        if let i = info {
            guard let s = DrivePieces.span(asked, size: i.size) else { _ = write(c, DrivePieces.refusal(416, size: i.size)); return }
            at = s.first
            last = s.last
            if req.method == "HEAD" { _ = opened(i.size, i.type); return }
        } else if case .from(let a, let b) = asked {
            at = a
            last = b
        }
        var previous: Int64 = 0
        while true {
            // The piece this place is in: one that's kept, or a new one asked of Google.
            let p = piece(file, at: at, previous: previous, last: last)
            var on = false
            reading: while true {
                switch read(p, at: at, most: 1 << 20, for: c) {
                case .gone:
                    break reading
                case .bytes(var data, let i):
                    guard opened(i.size, i.type) else { break reading }
                    // (No more than was asked for: a request can end inside a piece.)
                    if let l = last, at + Int64(data.count) - 1 > l { data = data.prefix(Int(l - at + 1)) }
                    guard write(c, data) else { break reading }
                    at += Int64(data.count)
                    lock.lock()
                    var t = tallies[file] ?? DrivePieces.Tally()
                    t.gave += Int64(data.count)
                    tallies[file] = t
                    lock.unlock()
                    if let l = last, at > l { break reading }
                case .whole:
                    // All of it has gone to the player: the next one, twice the size.
                    previous = p.planned
                    on = true
                    break reading
                case .ended(let how):
                    ended(how)
                    break reading
                }
            }
            release(p)
            guard on else { return }
            // (Where the request ends is known once anything of it has been sent; a piece that ended before the
            // first byte asked for means there is nothing there.)
            guard let l = last else {
                if !headSent { _ = write(c, DrivePieces.refusal(416, size: info?.size)) }
                return
            }
            guard at <= l else { return }
        }
    }

    private func tell(_ file: String, _ word: DrivePieces.Word, _ said: String) {
        if word == .limit {
            lock.lock(); held[file] = Date().addingTimeInterval(DriveDoor.holdFor); lock.unlock()
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: DriveDoor.heard, object: nil, userInfo: ["file": file, "word": word.rawValue, "said": said])
        }
    }

    // MARK: The pieces that are kept

    private enum Outcome {
        /// The piece came whole: this many bytes.
        case sent(Int64)
        /// Nobody wanted it any more (the film closed, or it was put out for a newer piece).
        case left
        /// Nothing is there (past the file's end).
        case past
        /// Google won't send it, or can't be reached.
        case stopped(DrivePieces.Word, String)
    }

    /// A piece of a film as it comes from Google: asked for once, and kept while the player reads on from it.
    private final class Piece {
        let file: String
        let first: Int64
        /// The size it was asked as, which the piece after it doubles (0: a small request, asked as it was).
        let planned: Int64
        let cond = NSCondition()
        // With `cond` held:
        /// Its last byte: the one asked for, then the file's own last when Google says the file ends sooner.
        var last: Int64
        var data = Data()
        var info: (size: Int64, type: String)?
        /// How it ended (`.sent`: it is whole); nil while it is coming.
        var end: Outcome?
        /// Nobody will read it: its line to Google is let go.
        var dropped = false
        // With the door's `lock` held:
        var readers = 0
        var used = Date()

        init(file: String, first: Int64, last: Int64, planned: Int64) {
            self.file = file
            self.first = first
            self.last = last
            self.planned = planned
        }

        /// Whether byte [at] is in it, or will be (not in one that failed, or was let go).
        func holds(_ at: Int64) -> Bool {
            cond.lock(); defer { cond.unlock() }
            if dropped { return false }
            if let e = end {
                guard case .sent = e else { return false }
            }
            return first <= at && at <= last
        }

        /// Whether it is whole and ends just before [at]: a read that carries on from it.
        func endsBefore(_ at: Int64) -> Bool {
            cond.lock(); defer { cond.unlock() }
            guard let e = end, case .sent = e else { return false }
            return last + 1 == at
        }

        func drop() {
            cond.lock()
            dropped = true
            cond.broadcast()
            cond.unlock()
        }
    }

    /// The piece byte [at] of [file] is in, with this reader counted on it (`release` when done). One that's kept
    /// when there is one: the player hangs up every few megabytes and asks again from where it was, and what
    /// Google was already asked for is waiting here. Otherwise a new piece, asked of Google: the size after
    /// [previous] (0: a new place; twice a kept piece's that ends just before), never past [last] (what the player
    /// asked for) or into a piece that's kept. A request for no more than `small` is asked as it is, and not kept,
    /// unless it carries on from the last one or from a kept piece: a player left short reads the film in 64 KB
    /// blocks, hundreds of them one after another, and each would be a request to Google.
    private func piece(_ file: String, at: Int64, previous: Int64, last: Int64?) -> Piece {
        lock.lock()
        var list = pieces[file] ?? []
        if let p = list.first(where: { $0.holds(at) }) {
            p.readers += 1
            p.used = Date()
            lock.unlock()
            return p
        }
        let size = known[file]?.size
        var bound = last
        if let s = size { bound = min(bound ?? (s - 1), s - 1) }
        let carried = list.first(where: { $0.endsBefore(at) })
        let little = bound.map { $0 >= at && $0 - at + 1 <= DriveDoor.small } ?? false
        let p: Piece
        if little, let b = bound, carried == nil, runs[file] != at {
            p = Piece(file: file, first: at, last: b, planned: 0)
            runs[file] = b + 1
        } else {
            // (A small request that carries on gets a whole piece, wherever it ends itself: the next ones are in it.)
            if little { bound = size.map { $0 - 1 } }
            var before = previous
            if before == 0, let c = carried { before = c.planned }
            var want = DrivePieces.piece(at: at, previous: before, last: bound)
            if let ahead = list.filter({ $0.first > at }).map({ $0.first }).min(), ahead - 1 < want.last { want.last = ahead - 1 }
            p = Piece(file: file, first: want.first, last: max(want.first, want.last), planned: DrivePieces.size(after: before))
            list.append(p)
            // The oldest that nobody reads make room.
            while list.count > DriveDoor.keeps,
                  let i = list.indices.filter({ list[$0].readers == 0 && list[$0] !== p }).min(by: { list[$0].used < list[$1].used }) {
                list[i].drop()
                list.remove(at: i)
            }
            pieces[file] = list
            // Another film's: nobody reads on from them now.
            for (other, theirs) in pieces where other != file {
                theirs.filter { $0.readers == 0 }.forEach { $0.drop() }
                let read = theirs.filter { $0.readers > 0 }
                pieces[other] = read.isEmpty ? nil : read
            }
        }
        p.readers = 1
        lock.unlock()
        Thread.detachNewThread { [weak self] in self?.fill(p) }
        return p
    }

    /// A reader is done with [p]. A piece that isn't kept (a small one, or a closed film's) is let go with its last.
    private func release(_ p: Piece) {
        lock.lock()
        p.readers -= 1
        p.used = Date()
        let orphan = p.readers <= 0 && !(pieces[p.file]?.contains { $0 === p } ?? false)
        lock.unlock()
        if orphan { p.drop() }
    }

    /// What a reader finds at a place in a piece.
    private enum Found {
        /// Some of the film from there on, and the file's size and kind.
        case bytes(Data, (size: Int64, type: String))
        /// The piece is whole, and ends before there.
        case whole
        /// It never came, or not as far as there.
        case ended(Outcome)
        /// The player has let go of its line.
        case gone
    }

    /// Up to [most] bytes of [p] from [at], waited for while they are still coming from Google.
    private func read(_ p: Piece, at: Int64, most: Int, for c: Int32) -> Found {
        p.cond.lock()
        defer { p.cond.unlock() }
        while true {
            let from = Int(at - p.first)
            if from >= 0, from < p.data.count, let i = p.info {
                let n = min(most, p.data.count - from)
                let start = p.data.startIndex + from
                return .bytes(p.data.subdata(in: start..<(start + n)), i)
            }
            if let e = p.end {
                if case .sent = e { return .whole }
                return .ended(e)
            }
            _ = p.cond.wait(until: Date().addingTimeInterval(0.5))
            if gone(c) { return .gone }
        }
    }

    private func fill(_ p: Piece) {
        let how = fetch(p)
        p.cond.lock()
        p.end = how
        p.cond.broadcast()
        p.cond.unlock()
        if case .sent = how { return }
        // It never came whole: not kept, so the film is asked for afresh there.
        lock.lock()
        if var list = pieces[p.file], let i = list.firstIndex(where: { $0 === p }) {
            list.remove(at: i)
            pieces[p.file] = list.isEmpty ? nil : list
        }
        lock.unlock()
    }

    // MARK: A piece from Google

    /// Google's answer to one request, as it arrives.
    private final class Pull {
        let cond = NSCondition()
        var response: HTTPURLResponse?
        var arrived = Data()
        var refusal = Data()
        var finished = false
        var error: Error?
    }

    /// [p] asked of Google, and kept as it arrives. A piece that stops part-way is asked for again from where it
    /// stopped; a sign-in Google turns down is replaced once.
    private func fetch(_ p: Piece) -> Outcome {
        let file = p.file
        var at = p.first
        var end = p.last
        var again = false
        var fresh = false
        var tries = 0
        // The most one request names: the whole piece, until Google's line drops part-way. Then what's left of it
        // is asked for as at a new place, 8 MB and twice as much each time one comes whole. (Asked for whole each
        // time, a line that dropped every few megabytes named the rest of a 64 MB piece over and over: ten times
        // what was sent, Tests/door.)
        var step = Int64.max
        func dropped() -> Bool {
            p.cond.lock(); defer { p.cond.unlock() }
            return p.dropped
        }
        func later(_ word: DrivePieces.Word, _ said: String) -> Outcome? {
            tries += 1
            guard let w = DrivePieces.wait(beforeTry: tries) else { return .stopped(word, said) }
            var slept = 0.0
            while slept < w {
                Thread.sleep(forTimeInterval: 0.25)
                slept += 0.25
                if dropped() { return .left }
            }
            return nil
        }
        while at <= end {
            if dropped() { return .left }
            guard let token = signIn(fresh) else {
                let inn = signedIn()
                return .stopped(inn ? .offline : .signedOut, inn ? "Google couldn't be reached to sign in again" : "nobody is signed in to Google")
            }
            fresh = false
            // (What this request names: `stop`. `end` is the piece's own last byte.)
            let stop = step >= end - at + 1 ? end : at + step - 1
            var r = URLRequest(url: source(file))
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            r.setValue("bytes=\(at)-\(stop)", forHTTPHeaderField: "Range")
            // The file as it is, never packed. Left to itself the app says it takes gzip, and a server of Google's
            // that packs a file then counts the range in the packed copy: a part of that can't be unpacked. (Seen
            // on Google's download servers, Tests/door/real.py. Apple's player and the TVs' ask this way too.)
            r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            r.timeoutInterval = 30
            let pull = Pull()
            let task = session.dataTask(with: r)
            lock.lock()
            pulls[task.taskIdentifier] = pull
            var t = tallies[file] ?? DrivePieces.Tally()
            t.ask(stop - at + 1)
            tallies[file] = t
            lock.unlock()
            watch?("asked Google for bytes=\(at)-\(stop) of \(file)")
            task.resume()
            // Its answer's head, or no answer at all.
            pull.cond.lock()
            while pull.response == nil && !pull.finished {
                _ = pull.cond.wait(until: Date().addingTimeInterval(0.5))
                if pull.response == nil && !pull.finished {
                    pull.cond.unlock()
                    if dropped() { task.cancel(); return .left }
                    pull.cond.lock()
                }
            }
            let response = pull.response
            let failed = pull.error
            pull.cond.unlock()
            guard let answer = response else {
                watch?("no answer from Google: \(failed?.localizedDescription ?? "nothing said")")
                if let out = later(.offline, "Google couldn't be reached (\(failed?.localizedDescription ?? "no answer"))") { return out }
                continue
            }
            let status = answer.statusCode
            guard status == 200 || status == 206 else {
                // Its words for the refusal, which come with it.
                pull.cond.lock()
                let until = Date().addingTimeInterval(5)
                while !pull.finished && Date() < until { _ = pull.cond.wait(until: until) }
                let body = pull.refusal
                pull.cond.unlock()
                task.cancel()
                let reason = DrivePieces.reason(body)
                let said = "Google answered \(status)" + (reason.map { " (\($0))" } ?? "")
                watch?("\(said) to bytes=\(at)-\(stop)")
                if status == 416 { return .past }
                switch DrivePieces.next(status: status, reason: reason, again: again) {
                case .send: return .stopped(.refused, said)
                case .signInAgain:
                    again = true
                    fresh = true
                case .wait:
                    if let out = later(.busy, said) { return out }
                case .stop(let word): return .stopped(word, said)
                }
                continue
            }
            if let packed = DrivePieces.header(answer.allHeaderFields, "Content-Encoding"), packed.lowercased() != "identity" {
                task.cancel()
                return .stopped(.refused, "Google sent the film packed (\(packed)), which can't be read a piece at a time")
            }
            let type = DrivePieces.header(answer.allHeaderFields, "Content-Type") ?? "video/mp4"
            var size: Int64?
            if status == 206 {
                guard let s = DrivePieces.sent(DrivePieces.header(answer.allHeaderFields, "Content-Range")), s.first == at else {
                    task.cancel()
                    return .stopped(.refused, "Google sent another part of the film than was asked for")
                }
                // The file ends before the piece does: the piece ends there too.
                if let all = s.size { end = min(end, all - 1) }
                if s.last < stop { end = min(end, s.last) }
                size = s.size
            } else {
                // The range was ignored: the whole file in one answer. Taken only where that is no more than a
                // piece (nothing bigger is ever held here).
                let whole = answer.expectedContentLength
                guard at == 0, whole > 0, whole <= DrivePieces.most else {
                    task.cancel()
                    return .stopped(.refused, "Google sent the whole film where a piece was asked for")
                }
                end = whole - 1
                size = whole
            }
            guard let all = size else {
                task.cancel()
                return .stopped(.refused, "Google didn't say how big the film is")
            }
            // Where the piece ends is known now, and the file's size: its readers can begin.
            p.cond.lock()
            if p.info == nil {
                p.info = (all, type)
                p.data.reserveCapacity(Int(end - p.first + 1))
            }
            p.last = end
            p.cond.broadcast()
            p.cond.unlock()
            lock.lock(); known[file] = (all, type); lock.unlock()
            // (This answer's own last byte: the file's, when Google sent the whole of a small file.)
            let upTo = status == 200 ? end : min(stop, end)
            var came: Int64 = 0
            while true {
                pull.cond.lock()
                while pull.arrived.isEmpty && !pull.finished {
                    _ = pull.cond.wait(until: Date().addingTimeInterval(0.5))
                    if pull.arrived.isEmpty && !pull.finished {
                        pull.cond.unlock()
                        if dropped() { task.cancel(); return .left }
                        pull.cond.lock()
                    }
                }
                var chunk = pull.arrived
                pull.arrived = Data()
                let finished = pull.finished
                pull.cond.unlock()
                if !chunk.isEmpty {
                    // (Never more than was asked for.)
                    let room = Int(upTo - at + 1)
                    if chunk.count > room { chunk = chunk.prefix(room) }
                    p.cond.lock()
                    p.data.append(chunk)
                    p.cond.broadcast()
                    p.cond.unlock()
                    at += Int64(chunk.count)
                    came += Int64(chunk.count)
                    lock.lock()
                    var t = tallies[file] ?? DrivePieces.Tally()
                    t.got += Int64(chunk.count)
                    tallies[file] = t
                    lock.unlock()
                    // (Looked at as it comes too: a piece that arrives without a pause was never let go.)
                    if !finished && dropped() { task.cancel(); return .left }
                }
                if finished && chunk.isEmpty { break }
                if finished {
                    pull.cond.lock(); let more = !pull.arrived.isEmpty; pull.cond.unlock()
                    if !more { break }
                }
            }
            guard at <= end else { break }
            if at > upTo {
                // That request came whole, and there's more of the piece: twice as much next.
                step = step > DrivePieces.most ? DrivePieces.first : DrivePieces.size(after: step)
                tries = 0
                continue
            }
            // Google's line dropped part-way: on from where it stopped, 8 MB first. At once while it was coming
            // (a megabyte or more of it since it was last asked for); after a wait, longer each time, when it
            // wasn't. (A second's wait after every drop left the player short, and a player left short asks for
            // the film in 64 KB blocks, hundreds of them: Tests/door.)
            watch?("Google's line stopped at byte \(at) of a piece that ends at \(end)")
            step = DrivePieces.first
            if came >= 1 << 20 { tries = 0; continue }
            if let out = later(.offline, "Google's line kept dropping") { return out }
        }
        return .sent(at - p.first)
    }

    private func pull(for task: URLSessionTask) -> Pull? {
        lock.lock(); defer { lock.unlock() }
        return pulls[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let p = pull(for: dataTask) {
            p.cond.lock()
            p.response = response as? HTTPURLResponse
            p.cond.broadcast()
            p.cond.unlock()
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let p = pull(for: dataTask) else { return }
        p.cond.lock()
        let status = p.response?.statusCode ?? 0
        if status == 200 || status == 206 { p.arrived.append(data) } else if p.refusal.count < 16384 { p.refusal.append(data) }
        p.cond.broadcast()
        p.cond.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let p = pull(for: task) else { return }
        p.cond.lock()
        p.finished = true
        p.error = error
        p.cond.broadcast()
        p.cond.unlock()
        lock.lock(); pulls[task.taskIdentifier] = nil; lock.unlock()
    }

    // MARK: The player's line

    private func readHead(_ c: Int32) -> String? {
        var all = [UInt8]()
        var buf = [UInt8](repeating: 0, count: 4096)
        let end: [UInt8] = [13, 10, 13, 10]
        while all.count < 16384 {
            let n = recv(c, &buf, buf.count, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            all.append(contentsOf: buf[0..<n])
            if all.count >= 4, let i = (0...(all.count - 4)).first(where: { Array(all[$0..<($0 + 4)]) == end }) {
                return String(bytes: all[0..<i], encoding: .utf8)
            }
        }
        return nil
    }

    private func write(_ c: Int32, _ words: String) -> Bool { return write(c, Data(words.utf8)) }

    /// All of [data] to the player; it waits here while the player isn't reading (its buffer full, a pause).
    private func write(_ c: Int32, _ data: Data) -> Bool {
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard var p = raw.baseAddress else { return true }
            var left = raw.count
            while left > 0 {
                let n = send(c, p, left, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                p += n
                left -= n
            }
            return true
        }
    }

    /// Whether the player has let go of its line (it does at every skip, and when the film closes).
    private func gone(_ c: Int32) -> Bool {
        var b: UInt8 = 0
        let n = recv(c, &b, 1, MSG_PEEK | MSG_DONTWAIT)
        if n == 0 { return true }
        if n < 0 { return errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR }
        return false
    }
}
