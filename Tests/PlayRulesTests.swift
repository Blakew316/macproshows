import Foundation

// How the Mac Pro plays a film above 1080p (Sources/PlayRules.swift): straight from Drive whenever it can.

func playRulesTests() {
    typealias Film = PlayRules.Film
    let uhd = Film(codec: "hvc1", width: 3840, height: 2160, rate: 23.976, hdr: false, dolbyOnly: false, pictureDecodes: true, soundDecodes: true)

    test("PlayRules: a big film plays straight from Drive unless this Mac can't") {
        equal(PlayRules.way(uhd, major: 12, minor: 7, slow: []), .direct)
        // On High Sierra too: it's tried, whatever the graphics card says of itself.
        equal(PlayRules.way(uhd, major: 10, minor: 13, slow: []), .direct)
        var f = uhd
        f.pictureDecodes = false
        equal(PlayRules.way(f, major: 12, minor: 7, slow: []), .studio("macOS here can't decode its picture"))
        f = uhd
        f.soundDecodes = false
        equal(PlayRules.way(f, major: 12, minor: 7, slow: []), .studio("macOS here can't decode its sound"))
        f = uhd
        f.dolbyOnly = true
        check(PlayRules.way(f, major: 12, minor: 7, slow: []) != .direct)
    }

    test("PlayRules: HDR plays straight where macOS shows it as it should (10.15 on)") {
        var f = uhd
        f.hdr = true
        equal(PlayRules.way(f, major: 12, minor: 0, slow: []), .direct)
        equal(PlayRules.way(f, major: 10, minor: 15, slow: []), .direct)
        equal(PlayRules.way(f, major: 11, minor: 0, slow: []), .direct)
        check(PlayRules.way(f, major: 10, minor: 14, slow: []) != .direct)
        check(PlayRules.way(f, major: 10, minor: 13, slow: []) != .direct)
    }

    test("PlayRules: films are told apart by kind") {
        equal(uhd.kind, "HEVC 2160p")
        var f = uhd
        f.hdr = true
        equal(f.kind, "HEVC 2160p HDR")
        f.rate = 59.94
        equal(f.kind, "HEVC 2160p HDR 60")
        // A wide film is short for its size.
        equal(Film(codec: "avc1", width: 3840, height: 1600, rate: 24).kind, "H.264 2160p")
        equal(Film(codec: "avc1", width: 2560, height: 1440, rate: 24).kind, "H.264 1440p")
        equal(Film(codec: "hev1", width: 2560, height: 1072, rate: 24).kind, "HEVC 1440p")
        equal(Film(codec: "av01", width: 3840, height: 2160, rate: 24).kind, "av01 2160p")
        equal(uhd.words, "HEVC 2160p, 3840 by 2160, 24 frames a second")
    }

    test("PlayRules: this Mac doesn't keep up only after three slow looks running, while it plays steadily") {
        var k = PlayRules.KeepsUp()
        // All its frames, or nearly: it keeps up, however long.
        for _ in 0..<50 { check(!k.look(shown: 23.4, rate: 23.976, steady: true)) }
        // Two slow looks, then a good one: the count starts over.
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        check(!k.look(shown: 23.9, rate: 23.976, steady: true))
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        // A look while it waits for the network, was just moved, or is hidden says nothing, and starts the count over.
        check(!k.look(shown: 2, rate: 23.976, steady: false))
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        check(!k.look(shown: 14, rate: 23.976, steady: true))
        check(k.look(shown: 14, rate: 23.976, steady: true))
        // Just under four fifths is slow; four fifths isn't.
        var edge = PlayRules.KeepsUp()
        for _ in 0..<10 { check(!edge.look(shown: 24 * 0.8, rate: 24, steady: true)) }
        check(!edge.look(shown: 19.1, rate: 24, steady: true))
        check(!edge.look(shown: 19.1, rate: 24, steady: true))
        check(edge.look(shown: 19.1, rate: 24, steady: true))
    }

    test("PlayRules: a macOS that never counts frames concludes nothing; one that did takes none as a still picture") {
        var never = PlayRules.KeepsUp()
        for _ in 0..<20 { check(!never.look(shown: 0, rate: 24, steady: true)) }
        var did = PlayRules.KeepsUp()
        check(!did.look(shown: 24, rate: 24, steady: true))
        check(!did.look(shown: 0, rate: 24, steady: true))
        check(!did.look(shown: 0, rate: 24, steady: true))
        check(did.look(shown: 0, rate: 24, steady: true))
        // Exactly half its frames, steadily: a file that says twice what it has, or a TV at 30 showing a 60-frame
        // film. Not this Mac falling behind.
        var half = PlayRules.KeepsUp()
        for _ in 0..<10 { check(!half.look(shown: 23.98, rate: 47.95, steady: true)) }
        for _ in 0..<10 { check(!half.look(shown: 30, rate: 59.94, steady: true)) }
        // A little under half is.
        check(!half.look(shown: 21, rate: 47.95, steady: true))
        check(!half.look(shown: 21, rate: 47.95, steady: true))
        check(half.look(shown: 21, rate: 47.95, steady: true))
        // A film that doesn't say how many frames it has is never judged.
        var unknown = PlayRules.KeepsUp()
        for _ in 0..<10 { check(!unknown.look(shown: 5, rate: 0, steady: true)) }
    }

    test("PlayRules: a film that shows no picture from its start is noticed once this Mac is known to count frames") {
        // Frames counted in its first seconds, before it was steady, show the count works: none after is a still picture.
        var k = PlayRules.KeepsUp()
        check(!k.look(shown: 22, rate: 24, steady: false))
        check(!k.look(shown: 0, rate: 24, steady: true))
        check(!k.look(shown: 0, rate: 24, steady: true))
        check(k.look(shown: 0, rate: 24, steady: true))
        // Counted in another film before (kept in the settings).
        var known = PlayRules.KeepsUp(counted: true)
        check(!known.look(shown: 0, rate: 24, steady: true))
        check(!known.look(shown: 0, rate: 24, steady: true))
        check(known.look(shown: 0, rate: 24, steady: true))
        check(known.counted)
        // A look that isn't steady still starts the count over.
        var broken = PlayRules.KeepsUp(counted: true)
        check(!broken.look(shown: 0, rate: 24, steady: true))
        check(!broken.look(shown: 0, rate: 24, steady: true))
        check(!broken.look(shown: 0, rate: 24, steady: false))
        check(!broken.look(shown: 0, rate: 24, steady: true))
        // Never counted, in this film or before: nothing is concluded.
        var never = PlayRules.KeepsUp()
        for _ in 0..<5 { check(!never.look(shown: 0, rate: 24, steady: true)) }
        check(!never.counted)
        // A film whose rate isn't a number is never judged.
        var odd = PlayRules.KeepsUp(counted: true)
        for _ in 0..<5 { check(!odd.look(shown: 0, rate: .infinity, steady: true)) }
        for _ in 0..<5 { check(!odd.look(shown: 0, rate: .nan, steady: true)) }
    }

    test("PlayRules: no picture at all is remembered for the film, not its kind") {
        var l = PlayRules.Learned.from(nil, machine: "m")
        l.noteSlow(film: "a", kind: nil)
        l.noteSlow(film: "b", kind: nil)
        check(l.viaStudio("a"))
        check(l.viaStudio("b"))
        equal(l.slowKinds, [])
        equal(l.slow, [:])
    }

    test("PlayRules: what a file says of itself that isn't a number doesn't stop the app") {
        equal(PlayRules.whole(23.976), 24)
        equal(PlayRules.whole(.nan), 0)
        equal(PlayRules.whole(.infinity), 0)
        equal(PlayRules.whole(-.infinity), 0)
        equal(PlayRules.whole(1e300), 1_000_000_000)
        var f = uhd
        f.rate = .infinity
        equal(f.words, "HEVC 2160p 60, 3840 by 2160")
        f.rate = .nan
        equal(f.words, "HEVC 2160p, 3840 by 2160")
    }

    test("PlayRules: what this Mac learned is kept, for the film at once and for its kind after two films") {
        var l = PlayRules.Learned.from(nil, machine: "macOS 12.7, X5690, RX 580")
        check(!l.viaStudio("a"))
        equal(l.slowKinds, [])
        l.noteSlow(film: "a", kind: "HEVC 2160p HDR")
        check(l.viaStudio("a"))
        check(!l.viaStudio("b"))
        // One film of a kind isn't the kind: the next is tried.
        equal(l.slowKinds, [])
        l.noteSlow(film: "a", kind: "HEVC 2160p HDR")
        equal(l.slowKinds, [])
        l.noteSlow(film: "b", kind: "HEVC 2160p HDR")
        equal(l.slowKinds, ["HEVC 2160p HDR"])
        let hdr = PlayRules.Film(codec: "hvc1", width: 3840, height: 2160, rate: 24, hdr: true)
        check(PlayRules.way(hdr, major: 12, minor: 7, slow: l.slowKinds) != .direct)
        // Another kind is still this Mac's own.
        equal(PlayRules.way(uhd, major: 12, minor: 7, slow: l.slowKinds), .direct)
        // It survives the settings.
        let again = PlayRules.Learned.from(l.stored, machine: "macOS 12.7, X5690, RX 580")
        equal(again, l)
        // On another Mac (a new card, processor or macOS) it's all tried afresh.
        let other = PlayRules.Learned.from(l.stored, machine: "macOS 12.7, X5690, RX 6800")
        check(!other.viaStudio("a"))
        equal(other.slowKinds, [])
        equal(other.machine, "macOS 12.7, X5690, RX 6800")
        // Nonsense in the settings is nothing learned.
        equal(PlayRules.Learned.from(["machine": "m", "films": 7, "slow": "x"], machine: "m").films, [:])
    }

    test("PlayRules: the family's pick in the menu stands over what was learned") {
        var l = PlayRules.Learned.from(nil, machine: "m")
        l.noteSlow(film: "a", kind: "HEVC 2160p")
        l.noteSlow(film: "b", kind: "HEVC 2160p")
        l.noteSlow(film: "c", kind: "HEVC 2160p")
        l.choose(film: "a", studio: false)
        check(!l.viaStudio("a"))
        check(l.chosenDirect("a"))
        // Its kind is still slow for the others (two films of it are left), but not for the one picked.
        equal(PlayRules.way(uhd, major: 12, minor: 7, slow: l.slowKinds, chosen: l.chosenDirect("a")), .direct)
        check(PlayRules.way(uhd, major: 12, minor: 7, slow: l.slowKinds, chosen: l.chosenDirect("d")) != .direct)
        // Picked for here, a film no longer counts against its kind: one film short of slow, the kind is tried again.
        l.choose(film: "b", studio: false)
        equal(l.slowKinds, [])
        equal(PlayRules.way(uhd, major: 12, minor: 7, slow: l.slowKinds, chosen: l.chosenDirect("d")), .direct)
        check(l.viaStudio("c"))
        // Picked for the Mac Studio, what was learned of its kind stays.
        l.noteSlow(film: "e", kind: "H.264 2160p")
        l.choose(film: "e", studio: true)
        equal(l.slow["H.264 2160p"] ?? [], ["e"])
        check(l.viaStudio("e"))
        check(!l.chosenDirect("e"))
        // A pick can't make macOS decode what it can't.
        var f = uhd
        f.soundDecodes = false
        check(PlayRules.way(f, major: 12, minor: 7, slow: [], chosen: true) != .direct)
        f = uhd
        f.pictureDecodes = false
        check(PlayRules.way(f, major: 12, minor: 7, slow: [], chosen: true) != .direct)
        // It does stand over colours this Mac shows wrong: HDR before 10.15, and Dolby Vision alone.
        f = uhd
        f.hdr = true
        check(PlayRules.way(f, major: 10, minor: 13, slow: []) != .direct)
        equal(PlayRules.way(f, major: 10, minor: 13, slow: [], chosen: true), .direct)
        f = uhd
        f.dolbyOnly = true
        check(PlayRules.way(f, major: 12, minor: 7, slow: []) != .direct)
        equal(PlayRules.way(f, major: 12, minor: 7, slow: [], chosen: true), .direct)
        // What's left survives the settings.
        equal(PlayRules.Learned.from(l.stored, machine: "m"), l)
    }

    test("PlayRules: a film that can't be opened is told from a sign-in that ran out") {
        check(PlayRules.cantOpen(domain: "AVFoundationErrorDomain", code: -11828))
        check(PlayRules.cantOpen(domain: "AVFoundationErrorDomain", code: -11833))
        // The connection lost, Google turning the hour-old sign-in away, anything unknown: asked again here first.
        check(!PlayRules.cantOpen(domain: "NSURLErrorDomain", code: -1005))
        check(!PlayRules.cantOpen(domain: "AVFoundationErrorDomain", code: -11800))
        check(!PlayRules.cantOpen(domain: "AVFoundationErrorDomain", code: -11819))
        check(!PlayRules.cantOpen(domain: "", code: 0))
    }

    test("PlayRules: Dolby Vision alone is told from Dolby Vision over an ordinary picture") {
        // Profile 5 (no picture under it): 01 00, profile 5 in the top 7 bits, compatible 0.
        check(PlayRules.dolbyOnly([1, 0, 5 << 1, 0x05, 0x00]))
        // Profile 8 over HDR10 (compatible 1), and over HLG (4).
        check(!PlayRules.dolbyOnly([1, 0, 8 << 1, 0x05, 0x10]))
        check(!PlayRules.dolbyOnly([1, 0, 8 << 1, 0x05, 0x40]))
        // Profile 8 that names no compatible picture is treated as alone.
        check(PlayRules.dolbyOnly([1, 0, 8 << 1, 0x05, 0x00]))
        // A note too short to read says nothing.
        check(!PlayRules.dolbyOnly([1, 0, 10]))
        check(!PlayRules.dolbyOnly([]))
    }

    test("PlayRules: a film's sign-in is renewed before its hour is up, while it plays") {
        // Plenty left: nothing.
        equal(PlayRules.stand(wants: true, stillFor: 0, signInLeft: 3000, viaStudio: false), .fine)
        equal(PlayRules.stand(wants: true, stillFor: 0, signInLeft: 240, viaStudio: false), .fine)
        // Under four minutes left, or run out already.
        equal(PlayRules.stand(wants: true, stillFor: 0, signInLeft: 239, viaStudio: false), .renew)
        equal(PlayRules.stand(wants: true, stillFor: 0, signInLeft: -500, viaStudio: false), .renew)
        // Paused: left alone, however long. It gets its new sign-in as it's played again.
        equal(PlayRules.stand(wants: false, stillFor: 0, signInLeft: -500, viaStudio: false), .fine)
        equal(PlayRules.stand(wants: false, stillFor: 900, signInLeft: 10, viaStudio: false), .fine)
        // The Mac Studio's conversion has no sign-in fixed in it.
        equal(PlayRules.stand(wants: true, stillFor: 0, signInLeft: nil, viaStudio: true), .fine)
    }

    test("PlayRules: a film that should be playing and stands still is opened again") {
        equal(PlayRules.stand(wants: true, stillFor: 15, signInLeft: 3000, viaStudio: false), .fine)
        equal(PlayRules.stand(wants: true, stillFor: 20, signInLeft: 3000, viaStudio: false), .reopen)
        // The Mac Studio's conversion is waited for longer.
        equal(PlayRules.stand(wants: true, stillFor: 45, signInLeft: nil, viaStudio: true), .fine)
        equal(PlayRules.stand(wants: true, stillFor: 60, signInLeft: nil, viaStudio: true), .reopen)
        // Still for a few seconds with its sign-in run out: a new sign-in first; still stuck after that, opened
        // again the long way (which says so when Google can't be reached).
        equal(PlayRules.stand(wants: true, stillFor: 10, signInLeft: -5, viaStudio: false), .renew)
        equal(PlayRules.stand(wants: true, stillFor: 25, signInLeft: -5, viaStudio: false), .reopen)
        // Paused and still: that's what paused is.
        equal(PlayRules.stand(wants: false, stillFor: 3600, signInLeft: 3000, viaStudio: false), .fine)
    }

    test("PlayRules: a skip opens the film again when the copy that's open can't be moved in") {
        check(!PlayRules.skipReopens(signInLeft: 3000, stillFor: 0))
        check(!PlayRules.skipReopens(signInLeft: 60, stillFor: 5))
        // Its sign-in has run out, or will before the skip is over.
        check(PlayRules.skipReopens(signInLeft: 59, stillFor: 0))
        check(PlayRules.skipReopens(signInLeft: -100, stillFor: 0))
        // It has stood still a while: skipping inside it went nowhere.
        check(PlayRules.skipReopens(signInLeft: 3000, stillFor: 8))
        check(PlayRules.skipReopens(signInLeft: nil, stillFor: 30))
        check(!PlayRules.skipReopens(signInLeft: nil, stillFor: 0))
    }

    test("PlayRules: where a film is, as the log says it") {
        equal(PlayRules.clock(0), "0:00")
        equal(PlayRules.clock(65), "1:05")
        equal(PlayRules.clock(3060.9), "51:00")
        equal(PlayRules.clock(3725), "1:02:05")
        equal(PlayRules.clock(-4), "0:00")
        equal(PlayRules.clock(.nan), "0:00")
    }
}
