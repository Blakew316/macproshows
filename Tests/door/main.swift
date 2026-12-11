import AVFoundation
import Foundation

// Apple's own player, playing a film through DriveDoor, against a stand-in for Google Drive that writes down every
// request it is sent (Tests/door/standin.py). Tests/door/run.sh makes the film, starts the stand-in and runs this.
//
// What it is for: Google counts a film's daily allowance by what a request names, and the player names "the whole
// rest of the film" at every start and skip. So the check that matters is read off the stand-in's own list, not off
// anything this app says of itself: with the door between them, no request to Google names more than one piece
// (64 MB), whatever the player does. The first part plays the same film the old way, straight at the stand-in, so the
// list is seen to catch what it is there to catch.
//
// It also goes through what stopped films: a sign-in Google turns down part-way, a line that drops, Google too
// busy, Google's daily limit, a pause, the film closed.
//
// And it counts the requests. Apple's player has a second reader that sends nothing the film was opened with:
// straight at Google it got nowhere, but through a door that answered it, it read the film again 64 KB at a request
// (thousands of requests to Google in half a minute). The door turns it away; this checks Google never hears of it.
//
// And it counts what Google was asked for against what the player took. The player takes a film ten megabytes at
// a request and hangs up; a door that asked Google afresh at each named two and a half times what the player took.
//
// `door host <the stand-in's port> <a film> [notes]` only opens the door and says where it is: Tests/door/bytes.py
// asks it for a film of random bytes as the player would, and checks every byte that comes. (Tests/door/real.py
// does the same with a file on Google's own servers.)
//
// It needs a Mac (AVFoundation); nobody hears it (the player is muted) and nothing is shown.

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments
if arguments.count >= 4, arguments[1] == "host" {
    let film = arguments[3]
    let lock = NSLock()
    var n = 1
    // (An address in place of the port: every film is that file. Tests/door/real.py gives one on Google's servers.)
    if arguments[2].hasPrefix("http"), let whole = URL(string: arguments[2]) {
        DriveDoor.shared.source = { _ in whole }
    } else {
        DriveDoor.shared.source = { URL(string: "http://127.0.0.1:\(arguments[2])/film/\($0)")! }
    }
    DriveDoor.shared.signIn = { again in
        lock.lock(); defer { lock.unlock() }
        if again { n += 1 }
        return "good-\(n)"
    }
    if arguments.count > 4 { DriveDoor.shared.watch = { print("NOTE " + $0) } }
    guard let url = DriveDoor.shared.url(for: film), let mark = DriveDoor.shared.headers.first else { print("FAILED: the door didn't open"); exit(1) }
    print("URL \(url.absoluteString)")
    print("MARK \(mark.key) \(mark.value)")
    _ = NotificationCenter.default.addObserver(forName: DriveDoor.heard, object: nil, queue: nil) { n in
        print("HEARD \(n.userInfo?["word"] ?? "") \(n.userInfo?["said"] ?? "")")
    }
    Thread.detachNewThread {
        while let line = readLine() {
            if line == "tally" { print("TALLY " + DriveDoor.shared.tally(film).words) }
            if line == "shut" { DriveDoor.shared.shut(film); print("SHUT") }
            if line == "letgo" { DriveDoor.shared.letGo(film); print("LETGO") }
            if line == "quit" { exit(0) }
        }
        exit(0)
    }
    dispatchMain()
}
guard arguments.count >= 3, let port = Int(arguments[1]) else {
    print("door <the stand-in's port> <the stand-in's list> [<the line to it: \"lag=150&mbps=300\">]")
    print("door host <the stand-in's port> <a film> [notes]")
    exit(2)
}
let listPath = arguments[2]
/// What the line to the stand-in is like, for the whole run (none: as quick as this Mac is, which no line to Google
/// is: the player behaves differently when an answer takes a moment to begin).
let line = arguments.count >= 4 && !arguments[3].isEmpty ? arguments[3] : nil
let base = "http://127.0.0.1:\(port)"
let piece = DrivePieces.most

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok      " : "  FAILED  ") + what)
    if !ok { failures += 1 }
}

// (So the main run loop always has something to wait on.)
let tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in }
DispatchQueue.global().asyncAfter(deadline: .now() + 900) {
    print("FAILED: still going after fifteen minutes")
    exit(1)
}

/// Turns the main run loop for [seconds], or until [done] says so.
@discardableResult
func turn(_ seconds: Double, until done: () -> Bool = { false }) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return done()
}

/// Tells the stand-in what to do next ("phase=skips", "dead=1", "drop=3145728", "limit=1", "busy=2").
func tell(_ what: String) {
    let done = DispatchSemaphore(value: 0)
    var ok = false
    URLSession.shared.dataTask(with: URL(string: "\(base)/control?\(what)")!) { _, r, _ in
        ok = (r as? HTTPURLResponse)?.statusCode == 200
        done.signal()
    }.resume()
    _ = done.wait(timeout: .now() + 5)
    if !ok { print("FAILED: the stand-in didn't answer"); exit(1) }
}

/// One request the stand-in was sent, as it wrote it down.
struct Ask {
    var n = 0
    var phase = ""
    var film = ""
    var range = ""
    var token = ""
    var status = 0
    var first: Int64 = 0
    var asked: Int64 = 0
    var sent: Int64 = 0
    var cut = false
}

func number(_ any: Any?) -> Int64 { return (any as? NSNumber)?.int64Value ?? 0 }

/// The stand-in's list ([phase]: only what it was sent in that part).
func asks(_ phase: String? = nil) -> [Ask] {
    guard let text = try? String(contentsOfFile: listPath, encoding: .utf8) else { return [] }
    var all: [Int: Ask] = [:]
    var order: [Int] = []
    for line in text.split(separator: "\n") {
        guard let j = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
        let n = Int(number(j["n"]))
        if j["done"] as? Bool == true {
            all[n]?.sent = number(j["sent"])
            all[n]?.cut = j["cut"] as? Bool ?? false
            continue
        }
        var a = Ask()
        a.n = n
        a.phase = j["phase"] as? String ?? ""
        a.film = j["film"] as? String ?? ""
        a.range = j["range"] as? String ?? "(none)"
        a.token = j["token"] as? String ?? ""
        a.status = Int(number(j["status"]))
        a.first = number(j["first"])
        a.asked = number(j["asked"])
        all[n] = a
        order.append(n)
    }
    return order.compactMap { all[$0] }.filter { phase == nil || $0.phase == phase }
}

/// What the door says it asked of Google, since this was last asked: one part's, and added up for the end, where
/// it is held against the stand-in's own list.
var counted: [String: DrivePieces.Tally] = [:]
@discardableResult
func tallied(_ film: String) -> DrivePieces.Tally {
    let t = DriveDoor.shared.tally(film)
    var all = counted[film] ?? DrivePieces.Tally()
    all.asks += t.asks
    all.asked += t.asked
    all.biggest = max(all.biggest, t.biggest)
    all.got += t.got
    all.gave += t.gave
    counted[film] = all
    return t
}

/// What the stand-in was sent in [phase], in a line; and, where it has to hold ([bounded]), that none of it named
/// more than a piece, and that it wasn't asked more than [atMost] times ([cuts]: not counting the requests that
/// followed a line the stand-in cut, one for each cut). [film]: and what the player took of it in that part.
@discardableResult
func said(_ phase: String, bounded: Bool, atMost: Int = 60, cuts: Bool = false, some: Bool = true, film: String? = "fast") -> [Ask] {
    let a = asks(phase)
    let most = a.map { $0.asked }.max() ?? 0
    let total = a.reduce(Int64(0)) { $0 + $1.asked }
    let sent = a.reduce(Int64(0)) { $0 + $1.sent }
    let over = a.filter { $0.asked > piece }
    let took = film.map { "; the player took \(DrivePieces.megabytes(tallied($0).gave))" } ?? ""
    print("  Google was asked \(a.count) times, for \(DrivePieces.megabytes(total)) in all (the most in one: \(DrivePieces.megabytes(most))), and sent \(DrivePieces.megabytes(sent))\(took)")
    if bounded {
        if some { check(!a.isEmpty, "Google was asked at all") }
        check(over.isEmpty, "no request named more than a piece (\(DrivePieces.megabytes(piece)))" + (over.first.map { ": \($0.range)" } ?? ""))
        // (Google limits how often it's asked, too: while the door answered the player's second reader, Google was
        // asked thousands of times in half a minute.)
        let after = cuts ? a.filter { $0.cut }.count : 0
        check(a.count - after <= atMost, "and it was asked no more than \(atMost) times (\(a.count - after))" + (cuts ? ", apart from once more after each of the \(after) cuts" : ""))
    }
    return a
}

// MARK: The player, as the app has it

let player = AVPlayer()
player.isMuted = true
var length = 0.0
var now: Double {
    let t = player.currentTime().seconds
    return t.isFinite ? t : 0
}

func clock(_ s: Double) -> String { return String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

/// Opens [url] and waits until it plays; false when it doesn't within half a minute.
func start(_ url: URL, headers: [String: String]? = nil) -> Bool {
    let asset = headers.map { AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": $0]) } ?? AVURLAsset(url: url)
    let item = AVPlayerItem(asset: asset)
    player.replaceCurrentItem(with: item)
    player.play()
    let began = Date()
    let ok = turn(30) { item.status == .readyToPlay && now > 0.5 }
    if item.status == .failed { print("  the player said: \(item.error?.localizedDescription ?? "nothing")") }
    length = item.duration.seconds.isFinite ? item.duration.seconds : 0
    if ok { print(String(format: "  playing after %.1f s (a film of %@)", Date().timeIntervalSince(began), clock(length))) }
    return ok
}

/// Whether the film gets [seconds] further in about that time (two seconds over at most).
func playsOn(_ seconds: Double) -> Bool {
    let from = now
    turn(seconds + 2) { now - from >= seconds }
    let got = now - from
    if got < seconds { print(String(format: "  it got %.1f s further in %.0f s", got, seconds + 2)) }
    return got >= seconds
}

/// Skips to [part] of the film (0...1) and says whether it is playing there within [within] seconds.
func skip(to part: Double, within: Double = 15) -> Bool {
    let to = length * part
    var landed = false
    let began = Date()
    player.seek(to: CMTime(seconds: to, preferredTimescale: 600)) { _ in landed = true }
    player.play()
    guard turn(within, until: { landed }) else { print("  the skip to \(clock(to)) never landed"); return false }
    let from = now
    let ok = turn(within) { now - from >= 2 } && abs(from - to) < 15
    print(String(format: "  skipped to %@: %@", clock(to), ok ? String(format: "playing there after %.1f s", Date().timeIntervalSince(began) - 2) : "not playing there (at \(clock(now)))"))
    return ok
}

/// The film's window closes, as the app closes it.
func shut(_ film: String? = nil) {
    player.pause()
    player.replaceCurrentItem(with: nil)
    if let f = film { DriveDoor.shared.shut(f) }
}

/// Nothing of [film] is kept in the door from here on, so what the player asks for next has to be asked of Google
/// (what's kept would answer a skip back to a place the film has been).
func forget(_ film: String) { DriveDoor.shared.shut(film) }

// MARK: The door, with the stand-in where Google is

let signInLock = NSLock()
var signIn = 1
var signIns = 0
DriveDoor.shared.source = { URL(string: "\(base)/film/\($0)")! }
DriveDoor.shared.signIn = { again in
    signInLock.lock(); defer { signInLock.unlock() }
    if again { signIn += 1; signIns += 1 }
    return "good-\(signIn)"
}
var notes: [String] = []
let notesLock = NSLock()
DriveDoor.shared.watch = { line in
    notesLock.lock(); notes.append(line); notesLock.unlock()
}
var heard: [(file: String, word: String, said: String)] = []
_ = NotificationCenter.default.addObserver(forName: DriveDoor.heard, object: nil, queue: .main) { n in
    heard.append((n.userInfo?["file"] as? String ?? "", n.userInfo?["word"] as? String ?? "", n.userInfo?["said"] as? String ?? ""))
}

// MARK: 1. The old way, so the list is seen to catch it

if let l = line {
    print("The line to the stand-in: \(l)")
    tell(l)
}
print("The old way: the player straight at Google, as builds up to 84 had it")
tell("phase=old")
if start(URL(string: "\(base)/film/fast")!, headers: ["Authorization": "Bearer good-1"]) {
    _ = playsOn(8)
    _ = skip(to: 0.6)
    _ = skip(to: 0.2)
    _ = skip(to: 0.85)
}
shut()
turn(2)
let old = said("old", bounded: false, film: nil)
let oldOver = old.filter { $0.asked > piece }
check(!oldOver.isEmpty, "the list catches it: \(oldOver.count) of its requests named more than a piece" + (oldOver.first.map { " (the first: \($0.range))" } ?? ""))

// MARK: 2. Through the door

print("Through the door: the film plays")
tell("phase=play")
guard let fast = DriveDoor.shared.url(for: "fast") else { print("FAILED: the door didn't open"); exit(1) }
let opened = start(fast, headers: DriveDoor.shared.headers)
check(opened, "the film opens and plays")
guard opened else { print("FAILED"); exit(1) }
check(playsOn(30), "it plays on for half a minute without standing still")
// (What the door counted, read at one moment: the stand-in's list is held against it at the end.)
let playing = tallied("fast")
check(playing.asked <= playing.gave + piece + (1 << 20), "Google was asked for no more than the player took, give or take a piece (\(DrivePieces.megabytes(playing.asked)) named, \(DrivePieces.megabytes(playing.gave)) taken)")
check(playing.asks <= 4 + Int(playing.gave / (32 << 20)), "and \(playing.asks) times for it, not at every request of the player's")
said("play", bounded: true, film: nil)

print("Skips")
tell("phase=skips")
check(skip(to: 0.6), "a skip forward plays")
check(skip(to: 0.2), "a skip back plays")
check(skip(to: 0.85), "a skip near the end plays")
said("skips", bounded: true)

print("The sign-in runs out while the film plays")
tell("phase=between")
_ = skip(to: 0.1)
signInLock.lock(); let dead = signIn; signInLock.unlock()
tell("phase=signin&dead=\(dead)")
check(playsOn(40), "it plays on for forty seconds with nothing to see")
var a = said("signin", bounded: true)
check(a.contains { $0.status == 401 }, "Google turned the old sign-in down (\(a.filter { $0.status == 401 }.count) times)")
check(a.contains { $0.status == 206 && $0.token != "good-\(dead)" }, "and the piece came with a new one")

print("The sign-in runs out, then a skip")
signInLock.lock(); let dead2 = signIn; signInLock.unlock()
forget("fast")
tell("phase=signin2&dead=\(dead2)")
check(skip(to: 0.4), "the skip plays")
a = said("signin2", bounded: true)
check(a.contains { $0.status == 401 } && a.contains { $0.status == 206 }, "turned down, then sent with a new sign-in")

print("Google's line drops every 3 MB")
forget("fast")
tell("phase=drop&drop=\(3 << 20)")
check(skip(to: 0.05), "a skip plays")
check(playsOn(25), "it plays on for twenty-five seconds")
a = said("drop", bounded: true, cuts: true)
check(a.filter { $0.cut }.count >= 3, "the line was cut \(a.filter { $0.cut }.count) times, and each time the rest was asked for from where it stopped")
tell("drop=0")

print("Google says it's too busy, twice")
forget("fast")
tell("phase=busy&busy=2")
check(skip(to: 0.7, within: 20), "the skip plays once Google answers")
a = said("busy", bounded: true)
check(a.filter { $0.status == 403 }.count == 2, "Google was asked again after each (\(a.filter { $0.status == 403 }.count) refusals)")

print("A pause")
tell("phase=pause")
player.pause()
turn(6)
let paused = asks().count
turn(20)
check(asks().count == paused, "a paused film asks Google for nothing more (\(asks().count - paused) requests in 20 s)")
player.play()
check(playsOn(5), "and plays on")
// (On a quick line what the film plays next is already kept, and Google isn't asked at all in this part.)
said("pause", bounded: true, some: false)

print("Google's daily limit for the film")
forget("fast")
tell("phase=limit&limit=1")
heard.removeAll()
_ = skip(to: 0.95, within: 6)
let told = turn(15) { heard.contains { $0.word == DrivePieces.Word.limit.rawValue } }
check(told, "the film's window is told it's the daily limit" + (heard.first.map { " (\"\($0.said)\")" } ?? ""))
player.pause()
turn(15)
// The player keeps asking; the door answers it without asking Google.
let before = asks("limit").count
let answered = DispatchSemaphore(value: 0)
var status = 0
var probe = URLRequest(url: fast)
probe.setValue("bytes=0-1", forHTTPHeaderField: "Range")
for (name, value) in DriveDoor.shared.headers { probe.setValue(value, forHTTPHeaderField: name) }
URLSession.shared.dataTask(with: probe) { _, r, _ in status = (r as? HTTPURLResponse)?.statusCode ?? 0; answered.signal() }.resume()
_ = answered.wait(timeout: .now() + 5)
turn(1)
a = said("limit", bounded: false)
check(status == 503 && a.count == before, "asked again, the door says no by itself: Google isn't asked (it answered \(status))")
check(a.count <= 3, "Google was asked \(a.count) times in all once it said so, not again and again")
shut("fast")

print("The limit has cleared, and the film is asked for again")
tell("phase=cleared&limit=0")
DriveDoor.shared.letGo("fast")
check(start(fast, headers: DriveDoor.shared.headers), "it opens and plays")
check(playsOn(5), "and plays on")
said("cleared", bounded: true)
shut("fast")
turn(2)

print("A film with its index at the end")
tell("phase=tail")
guard let tail = DriveDoor.shared.url(for: "tail") else { print("FAILED: the door didn't open"); exit(1) }
check(start(tail, headers: DriveDoor.shared.headers), "it opens and plays")
check(playsOn(10), "it plays on")
check(skip(to: 0.5), "a skip plays")
said("tail", bounded: true, film: "tail")

print("The film is closed")
tell("phase=closed")
shut("tail")
turn(4)
let closed = asks().count
turn(12)
check(asks().count == closed, "a closed film asks Google for nothing more (\(asks().count - closed) requests in 12 s)")

print("A request that isn't the film's own reader's")
tell("phase=stranger")
let knocked = DispatchSemaphore(value: 0)
var strangers = 0
var stranger = URLRequest(url: fast)
stranger.setValue("bytes=0-1", forHTTPHeaderField: "Range")
URLSession.shared.dataTask(with: stranger) { _, r, _ in strangers = (r as? HTTPURLResponse)?.statusCode ?? 0; knocked.signal() }.resume()
_ = knocked.wait(timeout: .now() + 5)
turn(1)
check(strangers == 401 && asks("stranger").isEmpty, "it is turned away (the door answered \(strangers)), and Google isn't asked (\(asks("stranger").count) requests)")
notesLock.lock()
let away = notes.filter { $0.hasPrefix("turned away") }.count
let own = notes.filter { $0.hasPrefix("the player asked") }.count
notesLock.unlock()
print("  in all the player asked the door \(own) times; \(away - 1) of those were its second reader's, turned away")

print("What the app writes in the Mac Studio's log, against the stand-in's own list")
for film in ["fast", "tail"] {
    tallied(film)
    let t = counted[film] ?? DrivePieces.Tally()
    let theirs = asks().filter { $0.film == film && $0.phase != "old" }
    let named = theirs.reduce(Int64(0)) { $0 + $1.asked }
    print("  \(film): \(t.words)")
    // (The app counts a request as it makes it; one let go that instant, at a skip, may never reach Google.)
    check(t.asks >= theirs.count && t.asks - theirs.count <= 2, "\(film): the app counted \(t.asks) requests, the stand-in \(theirs.count)")
    check(t.asked >= named && t.asked - named <= 2 * piece, "\(film): the app says they named \(DrivePieces.megabytes(t.asked)), the stand-in \(DrivePieces.megabytes(named))")
    check(t.biggest <= piece, "\(film): the most in one was \(DrivePieces.megabytes(t.biggest))")
}
print("  a new sign-in was asked for \(signIns) times")

notesLock.lock()
try? notes.joined(separator: "\n").write(toFile: listPath + ".door", atomically: true, encoding: .utf8)
notesLock.unlock()
print(failures == 0 ? "passed" : "FAILED: \(failures) of its checks")
exit(failures == 0 ? 0 : 1)
