import Foundation

// The Mac page's Wake Display button, where it needs no iPhone to check: what it sends the Mac Pro, and when.
//
// A screen that's switched off and on again (a television) can come back showing nothing, though the Mac Pro is
// awake and takes its picture to be up. Pulling the cable out and putting it back brings the picture, because the
// Mac Pro then starts sending it afresh. Putting the Mac Pro's display out and lighting it again asks the same of
// it, with two commands Woodruff Watch has had all along ("displaySleep" and "wake", Sources/Remote.swift): the
// button needs nothing new on the Mac Pro. It's the most a phone can ask; a Mac Pro that has lost sight of the
// screen altogether may want more than this.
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

    /// What a tap sends. A display that's out already ([asleep], as the Mac Pro's state says; nil when it doesn't
    /// say) is only lit: that alone starts the picture, and it's what the Mac Pro's sheet does. One that's lit is
    /// put out first, so that lighting it starts the picture again.
    static func steps(asleep: Bool?) -> [Step] {
        if asleep == true { return [Step(after: 0, op: "wake")] }
        return [Step(after: 0, op: "displaySleep"), Step(after: out, op: "wake")]
    }

    /// How long after a tap the button is free again, in seconds: its last command gone, and the screen given
    /// time to show the picture. A tap before then would put out a display that's only just been lit.
    static func length(asleep: Bool?) -> Double {
        return (steps(asleep: asleep).last?.after ?? 0) + showing
    }
}
