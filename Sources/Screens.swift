import Foundation

// The Mac's screens, where it needs no Mac to work out: what's said of one to the phone, which other mode a screen
// is set to for a moment so that its picture is sent afresh, and when looking for screens again has found one.
// Display.swift does the asking of macOS and of the graphics cards, and says why. Nothing here needs a Mac:
// Tests/ScreensTests.swift runs anywhere.

/// One screen, as macOS has it while it's plugged in and on.
struct Screen: Equatable {
    /// macOS's number for it.
    var id: UInt32
    /// Who made it and which model, as the screen itself says. One that says nothing has macOS's "unknown" here.
    var vendor: UInt32
    var model: UInt32
    /// Its size as it's set, in points, and how often it's drawn each second (0 when it doesn't say).
    var wide: Int
    var high: Int
    var hertz: Double

    /// The maker's three letters ("SNY" is Sony); nil when the screen didn't say who made it. Every maker has
    /// three capitals, kept five bits each in a number under 0x8000: anything else isn't a maker.
    var maker: String? {
        guard vendor < 0x8000 else { return nil }
        var letters = ""
        for shift in [10, 5, 0] {
            let letter = (vendor >> UInt32(shift)) & 0x1F
            guard (1...26).contains(letter), let scalar = Unicode.Scalar(64 + letter) else { return nil }
            letters.append(Character(scalar))
        }
        return letters
    }

    /// Whether it's a screen someone could look at: it says who made it. (With nothing plugged in, macOS may
    /// keep a screen of its own to draw on, which says nothing.)
    var real: Bool { return maker != nil }

    /// As the phone is told of it: "SNY 1920×1080 60 Hz".
    var said: String {
        var words = "\(maker ?? "?") \(wide)×\(high)"
        if hertz.isFinite, hertz >= 1, hertz < 1000 { words += " \(Int(hertz.rounded())) Hz" }
        return words
    }
}

/// One way a screen can be set.
struct ScreenMode: Equatable {
    /// Its size in points.
    var wide: Int
    var high: Int
    /// How many dots across the screen is sent (more than [wide] when each point is drawn with several).
    var dots: Int
    var hertz: Double
    /// macOS offers it for the desktop.
    var usable: Bool
    /// Its lines are sent every other one at a time: not something to put a desktop on.
    var interlaced: Bool
}

/// What's made of the Mac's screens.
enum Screens {
    /// How long a display that was dark is given to light, at most, in seconds: an output that's dark doesn't
    /// look, and macOS heeds one call to look in ten seconds, so one made too soon is one wasted.
    static let lit = 3.0
    /// How long after the display is lit the outputs are asked to look.
    static let settle = 0.5
    /// How long the outputs are given to find a screen, once asked.
    static let wait = 5.0
    /// How long a screen is left in another mode before it's set back.
    static let hold = 3.0

    /// What the phone is told of [screens]: each one there is to look at, in words.
    static func said(_ screens: [Screen]) -> [String] {
        return screens.filter { $0.real }.map { $0.said }
    }

    /// Which of [modes] a screen now set to [now] goes to for a moment, to have its picture sent afresh: where
    /// it is in the list, or nil when none will do. One of the same size drawn more or less often is best (the
    /// nearest in that): nothing on the screen moves. Failing that, the nearest in how many dots across. The
    /// same dots drawn at another size is never it: the screen is sent the very same picture, and nothing starts
    /// again.
    static func other(than now: ScreenMode, among modes: [ScreenMode]) -> Int? {
        let fit = modes.indices.filter { modes[$0].usable && !modes[$0].interlaced }
        let same = fit.filter {
            modes[$0].wide == now.wide && modes[$0].high == now.high && modes[$0].dots == now.dots
                && abs(modes[$0].hertz - now.hertz) > 0.01
        }
        if let nearest = same.min(by: { abs(modes[$0].hertz - now.hertz) < abs(modes[$1].hertz - now.hertz) }) { return nearest }
        let others = fit.filter { modes[$0].dots != now.dots }
        return others.min { abs(modes[$0].dots - now.dots) < abs(modes[$1].dots - now.dots) }
    }

    /// Whether looking again has found a screen: what's seen [now] isn't what was seen [before], and there's one
    /// to look at.
    static func found(before: [Screen], now: [Screen]) -> Bool {
        return now != before && now.contains { $0.real }
    }
}
