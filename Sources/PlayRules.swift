import Foundation

/// How this Mac plays a film above 1080p: straight from Drive, at its full quality, whenever it can, and as the Mac
/// Studio's conversion only when it can't. (It went by what the graphics card said of itself alone: a Mac whose card
/// said no never tried, and every big film came converted, smaller and re-made, with the Mac Studio on.)
///
/// It can't when macOS here can't decode the film's picture or its sound, when the picture is Dolby Vision with no
/// ordinary picture under it, when it's HDR on a macOS that shows HDR washed out, and when this Mac has shown it
/// doesn't keep up with films of that kind (`KeepsUp`, `Learned`). Nothing here touches a player or the screen: it
/// only works things out (Tests/PlayRulesTests.swift); Player.swift reads the film and does what this says.
enum PlayRules {
    /// What a film's file holds, read off its tracks once the player has opened it.
    struct Film: Equatable {
        /// The picture's kind as the file names it: "avc1" (H.264), "hvc1" or "hev1" (HEVC), "dvh1" (Dolby Vision).
        var codec = ""
        var width = 0
        var height = 0
        /// Frames a second, as the file says (0: it doesn't).
        var rate = 0.0
        /// HDR (PQ or HLG).
        var hdr = false
        /// Dolby Vision with no ordinary picture under it (profile 5): played as plain HEVC, its colours are wrong.
        var dolbyOnly = false
        /// macOS here decodes the picture, and the sound (true with no sound at all).
        var pictureDecodes = true
        var soundDecodes = true

        /// Films of one kind are as hard as each other for this Mac: "HEVC 2160p HDR", "H.264 2160p 60".
        var kind: String {
            let family: String
            switch codec {
            case "avc1", "avc3": family = "H.264"
            case "hvc1", "hev1", "dvh1", "dvhe": family = "HEVC"
            default: family = codec.isEmpty ? "video" : codec
            }
            // A wide film is short for its size (3840 by 1600): its width says how big it is too.
            let tall = max(height, width * 9 / 16)
            let size = tall >= 1800 ? "2160p" : tall >= 1250 ? "1440p" : "1080p"
            return family + " " + size + (hdr ? " HDR" : "") + (rate > 40 ? " 60" : "")
        }

        /// For the log: "HEVC 2160p HDR, 3840 by 2160, 24 frames a second".
        var words: String {
            return "\(kind), \(width) by \(height)" + (rate > 0 && rate.isFinite ? ", \(PlayRules.whole(rate)) frames a second" : "")
        }
    }

    /// [x] to the nearest whole number, for a film's size and for the log; 0 for what isn't a number at all. (A file
    /// can say anything of itself, and `Int` of what isn't a number stops the app with the film open.)
    static func whole(_ x: Double) -> Int {
        guard x.isFinite else { return 0 }
        return Int(max(-1e9, min(1e9, x)).rounded())
    }

    /// Straight from Drive, or the Mac Studio's conversion and why.
    enum Way: Equatable {
        case direct
        case studio(String)
    }

    /// macOS shows HDR on an ordinary screen as it should from 10.15; before that it comes out grey and washed out.
    static func showsHDR(major: Int, minor: Int) -> Bool { return major > 10 || (major == 10 && minor >= 15) }

    /// How [film] is played on a Mac with macOS [major].[minor] that has found the kinds [slow] too much for it.
    /// [chosen]: the family picked "straight from Drive" for this film in the menu. It then stays here however it
    /// looks or goes: its colours and what was found slow don't count. (A pick can't make macOS decode what it can't.)
    static func way(_ film: Film, major: Int, minor: Int, slow: Set<String>, chosen: Bool = false) -> Way {
        if !film.pictureDecodes { return .studio("macOS here can't decode its picture") }
        if !film.soundDecodes { return .studio("macOS here can't decode its sound") }
        if chosen { return .direct }
        if film.dolbyOnly { return .studio("it's Dolby Vision alone, which this Mac shows in the wrong colours") }
        if film.hdr && !showsHDR(major: major, minor: minor) { return .studio("it's HDR, which this macOS shows washed out") }
        if slow.contains(film.kind) { return .studio("this Mac didn't keep up with \(film.kind) films") }
        return .direct
    }

    /// Whether this Mac keeps up with a film it plays itself, looked at every ten seconds: how many frames a second
    /// reach the screen, against how many the film has.
    struct KeepsUp: Equatable {
        /// Under this share of the film's frames, a look is a slow one; this many slow looks running, and it doesn't.
        static let share = 0.8
        static let looks = 3
        private(set) var slow = 0
        /// A look once counted frames: the count works here, so none at all is the picture standing still.
        private(set) var counted: Bool

        /// [counted]: this Mac has counted frames before, in another film (kept in its settings). Without that, a
        /// film that showed no picture from its start was taken for a macOS that doesn't count, and never noticed.
        init(counted: Bool = false) { self.counted = counted }

        /// A look: [shown] frames a second reach the screen, of the film's [rate]. [steady]: it's playing at its own
        /// speed, on screen, not waiting for the network, and not just started or moved (else the look says nothing
        /// of this Mac, and the count starts over). True once this Mac plainly doesn't keep up.
        mutating func look(shown: Double, rate: Double, steady: Bool) -> Bool {
            // Frames counted at any look, steady or not, show that the count works here.
            if shown > 0 { counted = true }
            guard steady, rate >= 10, rate.isFinite else { slow = 0; return false }
            // No count at all, ever: this macOS doesn't say, and nothing is concluded.
            guard counted else { return false }
            // Exactly half its frames isn't this Mac falling behind: the file says twice the frames it has, or
            // the screen shows half as many a second as the film has (a 60-frame film on a TV at 30).
            let half = abs(shown / rate - 0.5) < 0.015
            slow = shown < rate * KeepsUp.share && !half ? slow + 1 : 0
            return slow >= KeepsUp.looks
        }
    }

    /// What this Mac has learned of itself, kept in its settings (`stored`).
    struct Learned: Equatable {
        /// This many films of one kind it didn't keep up with, and the kind goes to the Mac Studio from then on.
        static let filmsForAKind = 2
        /// The Mac it was learned on (its macOS, processor and graphics card): on another, it's all forgotten.
        var machine = ""
        /// Film → "slow" (this Mac didn't keep up with it), "studio" or "direct" (the family picked, in the menu).
        var films: [String: String] = [:]
        /// Kind → the films of it this Mac didn't keep up with.
        var slow: [String: [String]] = [:]

        /// The kinds that go to the Mac Studio without being tried again.
        var slowKinds: Set<String> { return Set(slow.filter { $0.value.count >= Learned.filmsForAKind }.keys) }

        /// Whether [film] is asked of the Mac Studio from its start (before its file is even opened here).
        func viaStudio(_ film: String) -> Bool { return films[film] == "slow" || films[film] == "studio" }
        /// The family picked "straight from Drive" for [film].
        func chosenDirect(_ film: String) -> Bool { return films[film] == "direct" }

        /// This Mac didn't keep up with [film], of [kind]. No [kind]: it showed no picture at all, which may be
        /// that one file, so the film is remembered and nothing is counted against its kind.
        mutating func noteSlow(film: String, kind: String?) {
            films[film] = "slow"
            guard let kind = kind else { return }
            var list = slow[kind] ?? []
            if !list.contains(film) { list.append(film) }
            slow[kind] = list
        }

        /// The family picked how [film] plays, in the menu. Picked for here, it no longer counts against its kind:
        /// a kind left one film short of slow is tried again.
        mutating func choose(film: String, studio: Bool) {
            films[film] = studio ? "studio" : "direct"
            if !studio { slow = slow.mapValues { $0.filter { $0 != film } }.filter { !$0.value.isEmpty } }
        }

        /// As kept in the settings.
        var stored: [String: Any] { return ["machine": machine, "films": films, "slow": slow] }

        /// What was kept, when it was learned on this [machine]; nothing otherwise (a new card, processor or macOS
        /// is tried afresh).
        static func from(_ stored: [String: Any]?, machine: String) -> Learned {
            var l = Learned()
            l.machine = machine
            guard let s = stored, s["machine"] as? String == machine else { return l }
            l.films = s["films"] as? [String: String] ?? [:]
            l.slow = s["slow"] as? [String: [String]] ?? [:]
            return l
        }
    }

    /// Whether a film that stopped with [domain] and [code] is one this Mac can't open at all (its format, or no
    /// decoder for it), rather than a sign-in that ran out or a connection that dropped.
    static func cantOpen(domain: String, code: Int) -> Bool {
        // AVFoundation's: -11828 not a format it knows, -11833 no decoder, -11821 decoding failed, -11849 and
        // -11853 the file's contents aren't what a player can use.
        return domain == "AVFoundationErrorDomain" && [-11828, -11833, -11821, -11849, -11853].contains(code)
    }

    // MARK: A film that stops by itself

    /// What the look every five seconds makes of a film that's open and at its place (PlayerWindow.stand).
    enum Stand: Equatable {
        case fine
        /// Google's sign-in, fixed in the film as it opened, is about to run out or has: a new copy of the film
        /// with a new one takes its place, where it is.
        case renew
        /// It should be playing and has stood still too long: opened again where it is.
        case reopen
    }

    /// A sign-in with less than this left (seconds) is renewed while the film plays.
    static let renewBefore = 240.0

    /// [wants]: it's meant to be playing (nobody paused it). [stillFor]: how long it hasn't moved, in seconds.
    /// [signInLeft]: how long the sign-in it was opened with lasts yet (nil: none is fixed in it, as with the Mac
    /// Studio's conversion). A paused film is left alone: it gets its new sign-in as it's played again.
    static func stand(wants: Bool, stillFor: Double, signInLeft: Double?, viaStudio: Bool) -> Stand {
        guard wants else { return .fine }
        // The Mac Studio's conversion may be waited for; a film straight from Drive that long has stopped.
        if stillFor >= (viaStudio ? 60 : 20) { return .reopen }
        if let left = signInLeft, left < renewBefore { return .renew }
        return .fine
    }

    /// A skip in a film straight from Drive: true when the film is opened again at the new place rather than moved
    /// inside the copy that's open, because that copy's sign-in has run out (or as good as) or it has stood still a
    /// while. A skip inside it would ask Google with the old sign-in, and go nowhere.
    static func skipReopens(signInLeft: Double?, stillFor: Double) -> Bool {
        if let left = signInLeft, left < 60 { return true }
        return stillFor >= 8
    }

    /// 3725 seconds as "1:02:05", 65 as "1:05".
    static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite && seconds > 0 ? Int(seconds) : 0
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return s >= 3600 ? "\(s / 3600):\(two(s % 3600 / 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
    }

    /// Dolby Vision's own note in a film's file ("dvcC" or "dvvC"): whether it has no ordinary picture under it
    /// (profile 5, or no compatible picture named). Bytes: the version (2), then profile in the top 7 bits of the
    /// third, and the compatible picture in the top 4 bits of the fifth (0: none).
    static func dolbyOnly(_ note: [UInt8]) -> Bool {
        guard note.count >= 5 else { return false }
        let profile = Int(note[2] >> 1)
        let compatible = Int(note[4] >> 4)
        return profile == 5 || compatible == 0
    }
}
