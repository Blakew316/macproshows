import Foundation

/// How Google Drive is asked for a film: in bounded pieces, never "from here to the end".
///
/// Apple's player asks for a film as "everything from this byte on" at every start, skip and try again, and lets go
/// after a few megabytes. Google doesn't say how it counts a file's daily download allowance; counted as what was
/// asked for, every one of those was the rest of a 50-80 GB film, and a few used the film's allowance up for the
/// whole family: Drive then answers 403 "downloadQuotaExceeded" to every device, for up to a day. The Google TVs and
/// the Apple apps were changed to ask in pieces (DriveRanges.kt, DriveStream.swift); this app wasn't, and from
/// build 82 it played the biggest films that way. Its films stood still with nothing said, and the TVs said
/// "its daily limit".
///
/// So the player asks this Mac (DriveDoor), and this asks Google for 8 MB at a new place, then twice as much each
/// time the read carries straight on, up to 64 MB: the TVs' pieces. The next piece is asked for only when the player
/// has taken the last one, so a player that stops reading (its buffer full, a skip, a pause) asks for nothing more.
/// A piece is kept while the player reads on from it (DriveDoor), so each part of a film is asked of Google once.
/// What's worked out, without a line to anything, is here; it's tested in Tests/DrivePiecesTests.swift.
enum DrivePieces {
    static let first: Int64 = 8 << 20
    static let most: Int64 = 64 << 20

    /// The piece after one of [previous] bytes (0: the first at a new place).
    static func size(after previous: Int64) -> Int64 {
        return previous <= 0 ? first : min(previous * 2, most)
    }

    /// The piece to ask Google for at [at], after one of [previous] bytes, never past [last] (the last byte wanted;
    /// nil while the file's size isn't known: Google stops at the file's end by itself).
    static func piece(at: Int64, previous: Int64, last: Int64?) -> (first: Int64, last: Int64) {
        let end = at + size(after: previous) - 1
        return (at, last.map { min(end, $0) } ?? end)
    }

    /// What the player asked this Mac for: from a byte on (to one, or to the end), the file's last bytes, or
    /// something that can't be read.
    enum Asked: Equatable {
        case from(Int64, to: Int64?)
        case last(Int64)
        case bad
    }

    /// A request's Range ("bytes=100-", "bytes=0-1", "bytes=-500"; none: the whole file). One range only.
    static func asked(_ range: String?) -> Asked {
        guard let r = range?.trimmingCharacters(in: .whitespaces), !r.isEmpty else { return .from(0, to: nil) }
        guard r.lowercased().hasPrefix("bytes="), !r.contains(",") else { return .bad }
        let parts = r.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return .bad }
        if parts[0].isEmpty {
            guard let n = Int64(parts[1]), n > 0 else { return .bad }
            return .last(n)
        }
        guard let a = Int64(parts[0]), a >= 0 else { return .bad }
        if parts[1].isEmpty { return .from(a, to: nil) }
        guard let b = Int64(parts[1]), b >= a else { return .bad }
        return .from(a, to: b)
    }

    /// The first and last byte [asked] comes to in a file of [size] bytes; nil when there's nothing of it there.
    static func span(_ asked: Asked, size: Int64) -> (first: Int64, last: Int64)? {
        guard size > 0 else { return nil }
        switch asked {
        case .bad: return nil
        case .last(let n): return (max(0, size - n), size - 1)
        case .from(let a, let b):
            guard a < size else { return nil }
            return (a, min(b ?? (size - 1), size - 1))
        }
    }

    /// Google's Content-Range ("bytes 0-99/12345"): the bytes it sends and the whole file's size (nil: "*").
    static func sent(_ contentRange: String?) -> (first: Int64, last: Int64, size: Int64?)? {
        guard let c = contentRange?.trimmingCharacters(in: .whitespaces), c.lowercased().hasPrefix("bytes ") else { return nil }
        let halves = c.dropFirst(6).split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard halves.count == 2 else { return nil }
        let ends = halves[0].split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard ends.count == 2, let a = Int64(ends[0]), let b = Int64(ends[1]), b >= a else { return nil }
        return (a, b, Int64(halves[1]))
    }

    /// One of an answer's headers, however the server wrote its name. (Google answers over HTTP/2, where every
    /// name is in small letters: "content-range". Looked up as "Content-Range" alone, that depends on macOS
    /// having put the capitals back, and without the Content-Range no piece is taken.)
    static func header(_ fields: [AnyHashable: Any], _ name: String) -> String? {
        if let v = fields[name] as? String { return v }
        for (k, v) in fields {
            if let key = k as? String, key.caseInsensitiveCompare(name) == .orderedSame { return v as? String }
        }
        return nil
    }

    /// Google's own word for a refusal, from its answer's body ("downloadQuotaExceeded", "userRateLimitExceeded").
    static func reason(_ body: Data) -> String? {
        guard let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let e = j["error"] as? [String: Any] else { return nil }
        if let all = e["errors"] as? [[String: Any]], let r = all.first?["reason"] as? String, !r.isEmpty { return r }
        return nil
    }

    /// Why a film isn't coming from Drive.
    enum Word: String, Equatable {
        /// Google's daily allowance for the file is used up ("downloadQuotaExceeded"): it clears by itself, usually
        /// within a day. Never asked again and again.
        case limit
        /// Google is busy or limiting how fast requests come, and stayed so.
        case busy
        /// Google turned the request down, with a new sign-in too.
        case refused
        /// The file isn't there (any more).
        case gone
        /// Nobody is signed in to Google here.
        case signedOut
        /// Google couldn't be reached.
        case offline
    }

    /// What to do with Google's answer to a piece.
    enum Next: Equatable {
        /// It's the piece: handed on to the player.
        case send
        /// Asked again with a new sign-in (a 401; or a 403 that isn't one of Google's limits: Google sometimes stops
        /// taking a token before it runs out and says so with a 403).
        case signInAgain
        /// Asked again shortly (Google is busy, or limiting how fast requests come).
        case wait
        case stop(Word)
    }

    /// [again]: a new sign-in has been tried for this piece already.
    static func next(status: Int, reason: String?, again: Bool) -> Next {
        let r = (reason ?? "").lowercased()
        switch status {
        case 200, 206: return .send
        case 401: return again ? .stop(.refused) : .signInAgain
        case 403:
            if r == "downloadquotaexceeded" { return .stop(.limit) }
            if r.contains("ratelimit") { return .wait }
            return again ? .stop(.refused) : .signInAgain
        case 404, 410: return .stop(.gone)
        case 429: return .wait
        case 500...599: return .wait
        default: return .stop(.refused)
        }
    }

    /// Seconds before try [n] (1, 2, …) of a piece Google was too busy for, or couldn't be reached for; nil: no more
    /// tries (half a minute in all: the player waits that long for an answer).
    static func wait(beforeTry n: Int) -> Double? {
        let waits: [Double] = [1, 2, 4, 8, 16]
        return n >= 1 && n <= waits.count ? waits[n - 1] : nil
    }

    /// A request as the player sent it: its method, its path, its Range, and everything it carried (the names in
    /// small letters). nil when it isn't one.
    static func request(_ head: String) -> (method: String, path: String, range: String?, headers: [String: String])? {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { continue }
            headers[l[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let path = String(first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        return (String(first[0]).uppercased(), path, headers["range"], headers)
    }

    /// The answer's head for the player: bytes [first]...[last] of a file of [size] bytes ([ranged]: it asked for a
    /// range; false: the whole file, as 200).
    static func head(first: Int64, last: Int64, size: Int64, type: String, ranged: Bool) -> String {
        var h = ranged ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        h += "Content-Type: \(type)\r\nAccept-Ranges: bytes\r\n"
        if ranged { h += "Content-Range: bytes \(first)-\(last)/\(size)\r\n" }
        h += "Content-Length: \(last - first + 1)\r\nConnection: close\r\n\r\n"
        return h
    }

    /// The answer when there's no film to send ([status]: 503 while Google won't send it, 416 past its end, 401 to
    /// a request that isn't the film's own, …).
    static func refusal(_ status: Int, size: Int64? = nil) -> String {
        let words: [Int: String] = [400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
                                    416: "Range Not Satisfiable", 502: "Bad Gateway", 503: "Service Unavailable"]
        var h = "HTTP/1.1 \(status) \(words[status] ?? "Error")\r\n"
        if status == 416, let s = size { h += "Content-Range: bytes */\(s)\r\n" }
        h += "Content-Length: 0\r\nConnection: close\r\n\r\n"
        return h
    }

    /// A film's Drive id as it may stand in a path: letters, digits, "-" and "_".
    static func isID(_ s: String) -> Bool {
        return !s.isEmpty && s.count <= 128 && s.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) || $0 == "-" || $0 == "_"
        }
    }

    /// What was asked of Google for one film, for the log: how many requests, and how many bytes they named.
    struct Tally: Equatable {
        var asks = 0
        var asked: Int64 = 0
        /// The most that one request named (counted, not taken from `most`: this line in the log is the check).
        var biggest: Int64 = 0
        var got: Int64 = 0
        /// What went on to the player. Held against `asked`, it says how much Google was asked for that nobody took
        /// (a piece is asked for whole, and the player may skip away from it). It can be more than Google sent: a
        /// part the player reads twice is asked of Google once (DriveDoor keeps it).
        var gave: Int64 = 0

        /// One more request, for [bytes].
        mutating func ask(_ bytes: Int64) {
            asks += 1
            asked += bytes
            biggest = max(biggest, bytes)
        }

        var words: String {
            return "asked Google \(asks) times for \(DrivePieces.megabytes(asked)) in all (the most in one: \(DrivePieces.megabytes(biggest))), was sent \(DrivePieces.megabytes(got)), and the player took \(DrivePieces.megabytes(gave))"
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: "%.0f MB", mb)
    }
}
