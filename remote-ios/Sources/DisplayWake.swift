import Foundation

// The Mac page's Wake Display button, where it needs no iPhone to check: what it sends the Mac Pro, and when.
//
// A screen that's switched off and on again (a television) can come back showing nothing, though the Mac Pro is
// awake. Pulling the cable out and putting it back brings the picture, because the Mac Pro then notices the
// screen and starts sending the picture afresh.
//
// A Mac Pro whose Woodruff Watch knows how is asked to do just that itself ("displayWake": it looks for its
// screens again and sends the picture afresh, Sources/Display.swift). It's known to by its saying which screens
// it sees. One with an older Woodruff Watch can only have its display put out and lit again ("displaySleep" and
// "wake"), which a television that was missed altogether doesn't answer to.
//
// A Mac Pro that looked and still sees no screen at all isn't sending a picture anywhere: no look made while it's
// awake has found the television (seen on the Mac Pro itself, 10 December 2026: awake, display lit, "sees no
// screen", and the button could only say so). What's left short of the cable is to put the Mac Pro to sleep and
// wake it: waking, its graphics card finds what's plugged into it from nothing (DisplayNap, below). That's
// offered, never done unasked.
//
// Keyboard.swift sends what's worked out here (wakeDisplay, napDisplay), and the button is App.swift's
// (StatusChip). Tests/PhoneTests.swift runs this anywhere.

/// What the Wake Display button sends, and how long it takes.
enum DisplayWake {
    /// One command to the Mac Pro: its name there ([op]), and how many seconds after the tap it goes ([after]).
    struct Step: Equatable {
        var after: Double
        var op: String
    }

    /// How long the display is left out before it's lit again, in seconds: long enough for a screen to see the
    /// picture go, and short of the five seconds a Mac set to wait that long gives before it asks for its password.
    static let out = 3.0
    /// How long a screen is given to show the picture once the display is lit, in seconds.
    static let showing = 3.0
    /// How long a Mac Pro that looks for its screens again is given, in seconds: for all it does (Screens.swift
    /// there keeps those times; a test holds this to them), the screen's own moment to show the picture, and the
    /// ten seconds macOS wants between two looks.
    static let looking = 14.0
    /// How long the button says that the Mac Pro saw no screen, in seconds.
    static let telling = 5.0

    /// Whether the Mac Pro can look for its screens again: it can when it says which it sees ([screens], from
    /// its state; nil from a Woodruff Watch before it could).
    static func looks(screens: [String]?) -> Bool {
        return screens != nil
    }

    /// What a tap sends. A Mac Pro that [looks] is asked to, and does the rest itself. Of one that can't, a
    /// display that's out already ([asleep], as its state says; nil when it doesn't say) is only lit, and one
    /// that's lit is put out first, so that lighting it starts the picture again.
    static func steps(asleep: Bool?, looks: Bool) -> [Step] {
        if looks { return [Step(after: 0, op: "displayWake")] }
        if asleep == true { return [Step(after: 0, op: "wake")] }
        return [Step(after: 0, op: "displaySleep"), Step(after: out, op: "wake")]
    }

    /// How long after a tap the button is free again, in seconds: its last command gone, and the screen given
    /// time to show the picture. A tap before then would undo what the last one started.
    static func length(asleep: Bool?, looks: Bool) -> Double {
        if looks { return looking }
        return (steps(asleep: asleep, looks: false).last?.after ?? 0) + showing
    }

    /// Whether the button has something to say once it's done: the Mac Pro looked, and sees no screen at all
    /// ([screens] as in looks). Then it's the cable or the screen, and no tap will bring the picture.
    static func missed(screens: [String]?) -> Bool {
        return screens?.isEmpty == true
    }
}

/// Putting a Mac Pro that sees no screen to sleep and waking it, so that it finds its screen afresh: what's to be
/// done at each moment, from what's known of the Mac Pro then. It's asked to sleep once, by whoever starts this;
/// the Mac Studio wakes it over the home network (the phone can't reach a Mac that's asleep), and once it's back
/// its display is lit and it looks for its screens.
struct DisplayNap {
    /// What to do now.
    enum Doing: Equatable {
        /// Nothing yet.
        case wait
        /// Have the Mac Studio call the Mac Pro awake (again).
        case call
        /// It's back: light its display and have it look for its screens.
        case light
        /// Done: it sees a screen.
        case found
        /// Done: it's there, and still sees no screen (or it never went to sleep).
        case missed
        /// Done: it didn't come back. It's asleep, and a key on its own keyboard wakes it.
        case stuck
    }

    /// How long the Mac Pro is left asleep before it's called, in seconds: called while it's still going to
    /// sleep, it doesn't hear.
    static let asleep = 8.0
    /// How long it's given to go, in seconds. One that's still there then didn't sleep.
    static let going = 40.0
    /// How long between two calls, in seconds.
    static let between = 5.0
    /// How long it's called for before it's given up on, in seconds.
    static let calling = 90.0
    /// How long it's given, once back, to light its display and find its screen, in seconds.
    static let finding = 20.0
    /// How long after its display is lit it's asked to look, in seconds.
    static let lit = 3.0

    private var gone: Double?
    private var first: Double?
    private var last: Double?
    private var back: Double?

    /// Whether it's worth offering: the Mac Pro sees no screen ([screens], as in DisplayWake.missed), and says
    /// it wakes when the home network calls it ([womp]; one that doesn't would only be left asleep).
    static func offered(womp: Bool?, screens: [String]?) -> Bool {
        return womp == true && DisplayWake.missed(screens: screens)
    }

    /// What to do [now] (seconds since it was asked to sleep), the Mac Pro being [there] or not and seeing
    /// [screens]. Asked about once a second until it answers with one of the four that end it.
    mutating func next(at now: Double, there: Bool, screens: [String]?) -> Doing {
        if let back {
            if screens?.isEmpty == false { return .found }
            return now - back >= DisplayNap.finding ? .missed : .wait
        }
        guard let gone else {
            if !there { self.gone = now; return .wait }
            return now >= DisplayNap.going ? .missed : .wait
        }
        if there {
            back = now
            return .light
        }
        if now - gone < DisplayNap.asleep { return .wait }
        if let first, now - first >= DisplayNap.calling { return .stuck }
        if let last, now - last < DisplayNap.between { return .wait }
        if first == nil { first = now }
        last = now
        return .call
    }
}
