import Foundation

/// The way a film comes from Google Drive. The player asks this Mac, on a line nothing but this Mac can reach
/// (127.0.0.1, a path only this app knows), and this asks Google in bounded pieces (DrivePieces says why: asked
/// "from here to the end", a few starts and skips used a film's daily allowance up for the whole family).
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
/// One piece is held in memory while the player takes it (64 MB at most for each line the player has open).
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
        let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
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
            lock.lock(); known[file] = (size, type); lock.unlock()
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
        func stopped(_ word: DrivePieces.Word, _ said: String) {
            if !headSent { _ = write(c, DrivePieces.refusal(word == .gone ? 404 : 503)) }
            tell(file, word, said)
        }
        // The size first where the request can't be placed without it (the file's last bytes, its head alone):
        // one byte is asked for, and Google's answer names the size.
        var needsSize = req.method == "HEAD"
        if case .last = asked { needsSize = true }
        if info == nil && needsSize {
            switch pull(file, 0, 0, nil, { size, type in
                self.lock.lock(); self.known[file] = (size, type); self.lock.unlock()
                info = (size, type)
                return true
            }) {
            case .stopped(let word, let said): stopped(word, said); return
            case .past: _ = write(c, DrivePieces.refusal(416)); return
            case .left, .sent: break
            }
            guard info != nil else { _ = write(c, DrivePieces.refusal(502)); return }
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
            let p = DrivePieces.piece(at: at, previous: previous, last: last)
            switch pull(file, p.first, p.last, c, opened) {
            case .sent(let n):
                guard n > 0 else { return }
                at += n
                previous = p.last - p.first + 1
            case .left: return
            case .past:
                if !headSent { _ = write(c, DrivePieces.refusal(416, size: info?.size)) }
                return
            case .stopped(let word, let said):
                stopped(word, said)
                return
            }
            guard let l = last, at <= l else { return }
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

    // MARK: A piece from Google

    private enum Outcome {
        /// The piece went to the player: this many bytes.
        case sent(Int64)
        /// The player has gone (it skipped, or the film closed).
        case left
        /// Nothing is there (past the file's end).
        case past
        /// Google won't send it, or can't be reached.
        case stopped(DrivePieces.Word, String)
    }

    /// Google's answer to one request, as it arrives.
    private final class Pull {
        let cond = NSCondition()
        var response: HTTPURLResponse?
        var arrived = Data()
        var refusal = Data()
        var finished = false
        var error: Error?
    }

    /// Bytes [first]...[to] of [file] asked of Google and written to the player's line [c] as they arrive (nil:
    /// to nobody, only to learn the file's size). A piece that stops part-way is asked for again from where it
    /// stopped; a sign-in Google turns down is replaced once. [opened]: Google's first good answer, with the file's
    /// size and kind; false ends it.
    private func pull(_ file: String, _ first: Int64, _ to: Int64, _ c: Int32?, _ opened: (Int64, String) -> Bool) -> Outcome {
        var at = first
        var end = to
        var again = false
        var fresh = false
        var tries = 0
        var told = false
        func later(_ word: DrivePieces.Word, _ said: String) -> Outcome? {
            tries += 1
            guard let w = DrivePieces.wait(beforeTry: tries) else { return .stopped(word, said) }
            var slept = 0.0
            while slept < w {
                Thread.sleep(forTimeInterval: 0.25)
                slept += 0.25
                if let c = c, gone(c) { return .left }
            }
            return nil
        }
        while at <= end {
            if let c = c, gone(c) { return .left }
            guard let token = signIn(fresh) else {
                let inn = signedIn()
                return .stopped(inn ? .offline : .signedOut, inn ? "Google couldn't be reached to sign in again" : "nobody is signed in to Google")
            }
            fresh = false
            var r = URLRequest(url: source(file))
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            r.setValue("bytes=\(at)-\(end)", forHTTPHeaderField: "Range")
            r.timeoutInterval = 30
            let p = Pull()
            let task = session.dataTask(with: r)
            lock.lock()
            pulls[task.taskIdentifier] = p
            var t = tallies[file] ?? DrivePieces.Tally()
            t.ask(end - at + 1)
            tallies[file] = t
            lock.unlock()
            watch?("asked Google for bytes=\(at)-\(end) of \(file)")
            task.resume()
            // Its answer's head, or no answer at all.
            p.cond.lock()
            while p.response == nil && !p.finished {
                _ = p.cond.wait(until: Date().addingTimeInterval(0.5))
                if p.response == nil && !p.finished, let c = c {
                    p.cond.unlock()
                    if gone(c) { task.cancel(); return .left }
                    p.cond.lock()
                }
            }
            let response = p.response
            let failed = p.error
            p.cond.unlock()
            guard let answer = response else {
                watch?("no answer from Google: \(failed?.localizedDescription ?? "nothing said")")
                if let out = later(.offline, "Google couldn't be reached (\(failed?.localizedDescription ?? "no answer"))") { return out }
                continue
            }
            let status = answer.statusCode
            guard status == 200 || status == 206 else {
                // Its words for the refusal, which come with it.
                p.cond.lock()
                let until = Date().addingTimeInterval(5)
                while !p.finished && Date() < until { _ = p.cond.wait(until: until) }
                let body = p.refusal
                p.cond.unlock()
                task.cancel()
                let reason = DrivePieces.reason(body)
                let said = "Google answered \(status)" + (reason.map { " (\($0))" } ?? "")
                watch?("\(said) to bytes=\(at)-\(end)")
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
            let type = (answer.allHeaderFields["Content-Type"] as? String) ?? "video/mp4"
            var size: Int64?
            if status == 206 {
                guard let s = DrivePieces.sent(answer.allHeaderFields["Content-Range"] as? String), s.first == at else {
                    task.cancel()
                    return .stopped(.refused, "Google sent another part of the film than was asked for")
                }
                end = min(end, s.last)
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
            if !told, let s = size {
                told = true
                guard opened(s, type) else { task.cancel(); return .left }
            }
            var came: Int64 = 0
            while true {
                p.cond.lock()
                while p.arrived.isEmpty && !p.finished {
                    _ = p.cond.wait(until: Date().addingTimeInterval(0.5))
                    if p.arrived.isEmpty && !p.finished, let c = c {
                        p.cond.unlock()
                        if gone(c) { task.cancel(); return .left }
                        p.cond.lock()
                    }
                }
                let chunk = p.arrived
                p.arrived = Data()
                let finished = p.finished
                p.cond.unlock()
                if !chunk.isEmpty {
                    if let c = c, !write(c, chunk) { task.cancel(); return .left }
                    at += Int64(chunk.count)
                    came += Int64(chunk.count)
                    lock.lock()
                    var t = tallies[file] ?? DrivePieces.Tally()
                    t.got += Int64(chunk.count)
                    tallies[file] = t
                    lock.unlock()
                }
                if finished && chunk.isEmpty { break }
                if finished {
                    p.cond.lock(); let more = !p.arrived.isEmpty; p.cond.unlock()
                    if !more { break }
                }
            }
            guard at <= end else { break }
            // Google's line dropped part-way: the rest of the piece, from where it stopped. At once while it was
            // coming (a megabyte or more of it since it was last asked for); after a wait, longer each time, when
            // it wasn't. (A second's wait after every drop left the player short, and a player left short asks
            // for the film in 64 KB blocks, hundreds of them: Tests/door.)
            watch?("Google's line stopped at byte \(at) of a piece that ends at \(end)")
            if came >= 1 << 20 { tries = 0; continue }
            if let out = later(.offline, "Google's line kept dropping") { return out }
        }
        return .sent(at - first)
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
