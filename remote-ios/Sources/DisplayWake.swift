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
// Keyboard.swift sends what's worked out here (wakeDisplay), and the button is App.swift's (StatusChip).
// Tests/PhoneTests.swift runs this anywhere.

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
