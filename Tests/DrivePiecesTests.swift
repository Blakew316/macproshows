import Foundation

// How Google Drive is asked for a film (Sources/DrivePieces.swift): in bounded pieces, never "to the end".

func drivePiecesTests() {
    let mb: Int64 = 1 << 20

    test("DrivePieces: 8 MB at a new place, then twice as much, never more than 64 MB") {
        equal(DrivePieces.size(after: 0), 8 * mb)
        equal(DrivePieces.size(after: 8 * mb), 16 * mb)
        equal(DrivePieces.size(after: 16 * mb), 32 * mb)
        equal(DrivePieces.size(after: 32 * mb), 64 * mb)
        equal(DrivePieces.size(after: 64 * mb), 64 * mb)
    }

    test("DrivePieces: no piece ever names more than 64 MB, whatever the player asked for") {
        // A 70 GB film read from its start to its end, the way the player asks ("everything from here on").
        let size: Int64 = 70 * 1024 * mb
        var at: Int64 = 0
        var previous: Int64 = 0
        var asks = 0
        var most: Int64 = 0
        var named: Int64 = 0
        while at < size {
            let p = DrivePieces.piece(at: at, previous: previous, last: size - 1)
            let n = p.last - p.first + 1
            check(p.first == at && n > 0)
            most = max(most, n)
            named += n
            asks += 1
            at = p.last + 1
            previous = n
        }
        equal(most, 64 * mb)
        // What's named in all is the film, once: not the rest of it at every request.
        equal(named, size)
        check(asks < 1200)
    }

    test("DrivePieces: a piece stops at what the player asked for, and at the file's end") {
        let p = DrivePieces.piece(at: 0, previous: 0, last: 1)
        check(p.first == 0 && p.last == 1)
        let q = DrivePieces.piece(at: 100, previous: 0, last: nil)
        check(q.first == 100 && q.last == 100 + 8 * mb - 1)
        let r = DrivePieces.piece(at: 1000, previous: 64 * mb, last: 1500)
        check(r.first == 1000 && r.last == 1500)
    }

    test("DrivePieces: the player's Range") {
        equal(DrivePieces.asked(nil), .from(0, to: nil))
        equal(DrivePieces.asked("bytes=0-1"), .from(0, to: 1))
        equal(DrivePieces.asked("bytes=6029312-"), .from(6029312, to: nil))
        equal(DrivePieces.asked("bytes=6029312-175123344"), .from(6029312, to: 175123344))
        equal(DrivePieces.asked("bytes=-500"), .last(500))
        equal(DrivePieces.asked("Bytes=5-9"), .from(5, to: 9))
        equal(DrivePieces.asked("bytes=9-5"), .bad)
        equal(DrivePieces.asked("bytes=0-1,5-9"), .bad)
        equal(DrivePieces.asked("lines=0-1"), .bad)
        equal(DrivePieces.asked("bytes=a-b"), .bad)
    }

    test("DrivePieces: where a request lies in the file") {
        var s = DrivePieces.span(.from(0, to: nil), size: 1000)
        check(s?.first == 0 && s?.last == 999)
        s = DrivePieces.span(.from(10, to: 5000), size: 1000)
        check(s?.first == 10 && s?.last == 999)
        s = DrivePieces.span(.last(100), size: 1000)
        check(s?.first == 900 && s?.last == 999)
        s = DrivePieces.span(.last(5000), size: 1000)
        check(s?.first == 0 && s?.last == 999)
        check(DrivePieces.span(.from(1000, to: nil), size: 1000) == nil)
        check(DrivePieces.span(.bad, size: 1000) == nil)
        check(DrivePieces.span(.from(0, to: nil), size: 0) == nil)
    }

    test("DrivePieces: Google's Content-Range") {
        var c = DrivePieces.sent("bytes 0-99/12345")
        check(c?.first == 0 && c?.last == 99 && c?.size == 12345)
        c = DrivePieces.sent("bytes 8388608-16777215/75161927680")
        check(c?.first == 8388608 && c?.last == 16777215 && c?.size == 75161927680)
        c = DrivePieces.sent("bytes 0-99/*")
        check(c?.first == 0 && c?.last == 99 && c?.size == nil)
        check(DrivePieces.sent(nil) == nil)
        check(DrivePieces.sent("bytes */12345") == nil)
        check(DrivePieces.sent("0-99/12345") == nil)
    }

    test("DrivePieces: an answer's header is found however its name is written") {
        // Google answers over HTTP/2: every name in small letters.
        let small: [AnyHashable: Any] = ["content-range": "bytes 0-9/100", "content-type": "video/x-matroska"]
        equal(DrivePieces.header(small, "Content-Range"), "bytes 0-9/100")
        equal(DrivePieces.header(small, "Content-Type"), "video/x-matroska")
        equal(DrivePieces.sent(DrivePieces.header(small, "Content-Range"))?.size, 100)
        let usual: [AnyHashable: Any] = ["Content-Range": "bytes 5-9/10", "CONTENT-TYPE": "video/mp4"]
        equal(DrivePieces.header(usual, "Content-Range"), "bytes 5-9/10")
        equal(DrivePieces.header(usual, "Content-Type"), "video/mp4")
        check(DrivePieces.header(usual, "Content-Length") == nil)
        check(DrivePieces.header([:], "Content-Range") == nil)
    }

    test("DrivePieces: Google's word for a refusal") {
        let body = "{\"error\": {\"errors\": [{\"domain\": \"usageLimits\", \"reason\": \"downloadQuotaExceeded\", \"message\": \"The download quota for this file has been exceeded.\"}], \"code\": 403, \"message\": \"The download quota for this file has been exceeded.\"}}"
        equal(DrivePieces.reason(Data(body.utf8)), "downloadQuotaExceeded")
        check(DrivePieces.reason(Data("<html>no</html>".utf8)) == nil)
        check(DrivePieces.reason(Data()) == nil)
        check(DrivePieces.reason(Data("{\"error\": \"invalid_grant\"}".utf8)) == nil)
    }

    test("DrivePieces: Google's daily limit stops the film at once, and is never asked again and again") {
        equal(DrivePieces.next(status: 403, reason: "downloadQuotaExceeded", again: false), .stop(.limit))
        equal(DrivePieces.next(status: 403, reason: "downloadQuotaExceeded", again: true), .stop(.limit))
    }

    test("DrivePieces: a sign-in Google turns down is replaced once") {
        equal(DrivePieces.next(status: 401, reason: nil, again: false), .signInAgain)
        equal(DrivePieces.next(status: 401, reason: "authError", again: true), .stop(.refused))
        // A 403 that isn't one of Google's limits: Google stopped taking the token before it ran out.
        equal(DrivePieces.next(status: 403, reason: "forbidden", again: false), .signInAgain)
        equal(DrivePieces.next(status: 403, reason: nil, again: true), .stop(.refused))
    }

    test("DrivePieces: what passes by itself is waited for, half a minute at most") {
        equal(DrivePieces.next(status: 403, reason: "userRateLimitExceeded", again: false), .wait)
        equal(DrivePieces.next(status: 403, reason: "rateLimitExceeded", again: false), .wait)
        equal(DrivePieces.next(status: 429, reason: nil, again: false), .wait)
        equal(DrivePieces.next(status: 500, reason: nil, again: false), .wait)
        equal(DrivePieces.next(status: 503, reason: "backendError", again: false), .wait)
        equal(DrivePieces.next(status: 404, reason: "notFound", again: false), .stop(.gone))
        equal(DrivePieces.next(status: 206, reason: nil, again: false), .send)
        equal(DrivePieces.next(status: 200, reason: nil, again: false), .send)
        var total = 0.0
        var n = 1
        while let w = DrivePieces.wait(beforeTry: n) { total += w; n += 1 }
        equal(n, 6)
        check(total <= 31)
        check(DrivePieces.wait(beforeTry: 0) == nil)
    }

    test("DrivePieces: the player's request is read") {
        var r = DrivePieces.request("GET /abc/1AbC_d-9?x=1 HTTP/1.1\r\nHost: 127.0.0.1:5000\r\nrange: bytes=0-1\r\nAccept: */*")
        check(r?.method == "GET" && r?.path == "/abc/1AbC_d-9" && r?.range == "bytes=0-1")
        // (What else it carried, whatever case its name was sent in: the door looks for the film's own mark there.)
        check(r?.headers["host"] == "127.0.0.1:5000" && r?.headers["accept"] == "*/*" && r?.headers["x-woodruff-film"] == nil)
        r = DrivePieces.request("GET /abc/x HTTP/1.1\r\nX-Woodruff-Film: abc123\r\nRange: bytes=5-")
        check(r?.headers["x-woodruff-film"] == "abc123" && r?.range == "bytes=5-")
        r = DrivePieces.request("HEAD /abc/x HTTP/1.1\r\nHost: h")
        check(r?.method == "HEAD" && r?.path == "/abc/x" && r?.range == nil)
        check(DrivePieces.request("nonsense") == nil)
        check(DrivePieces.isID("1AbC_d-9"))
        check(!DrivePieces.isID("../etc"))
        check(!DrivePieces.isID(""))
        check(!DrivePieces.isID("a b"))
    }

    test("DrivePieces: the answer to the player names what it asked for, not the piece") {
        let h = DrivePieces.head(first: 100, last: 999, size: 1000, type: "video/mp4", ranged: true)
        check(h.hasPrefix("HTTP/1.1 206 Partial Content\r\n"))
        check(h.contains("Content-Range: bytes 100-999/1000\r\n"))
        check(h.contains("Content-Length: 900\r\n"))
        check(h.contains("Content-Type: video/mp4\r\n"))
        check(h.hasSuffix("\r\n\r\n"))
        let w = DrivePieces.head(first: 0, last: 999, size: 1000, type: "video/mp4", ranged: false)
        check(w.hasPrefix("HTTP/1.1 200 OK\r\n") && !w.contains("Content-Range") && w.contains("Content-Length: 1000\r\n"))
        check(DrivePieces.refusal(503).hasPrefix("HTTP/1.1 503 Service Unavailable\r\n"))
        check(DrivePieces.refusal(401).hasPrefix("HTTP/1.1 401 Unauthorized\r\n"))
        check(DrivePieces.refusal(416, size: 1000).contains("Content-Range: bytes */1000\r\n"))
    }

    test("DrivePieces: what was asked of Google is said in plain sizes") {
        var t = DrivePieces.Tally()
        t.ask(8 * mb)
        t.ask(32 * mb)
        t.ask(16 * mb)
        t.got = 40 * mb
        t.gave = 38 * mb
        // (The most in one is what was counted, not the most there may be: the line in the log is the check.)
        equal(t.words, "asked Google 3 times for 56 MB in all (the most in one: 32 MB), was sent 40 MB, and the player took 38 MB")
        equal(t.biggest, 32 * mb)
        equal(DrivePieces.megabytes(3 * 1024 * mb), "3.0 GB")
    }
}
