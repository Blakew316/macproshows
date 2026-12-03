import Foundation

/// What the phone holds down on the Mac Pro (the mouse button, for a drag; modifier keys), as it tells the Mac Pro:
/// when the button is pressed, and each second for as long as anything is held. The Mac Pro lets go of whatever
/// goes unsaid for a few seconds (Commands.Held, in the Mac's Sources/Commands.swift): the phone may have gone, or
/// its word that it let go may have been lost on the way. Also what the last finger lifting from the trackpad
/// ends, a drag among it.
///
/// Nothing here needs an iPhone: Tests/PhoneTests.swift runs anywhere.
enum Holding {
    /// The button pressed. "renewed" is the phone's promise to say each second that it's still held ([said]): the
    /// Mac Pro then counts the button by that word alone, and lets go when it stops. (A phone before this one made
    /// no such promise: for it, any word at all keeps the button held.)
    static let press: [String: Any] = ["op": "press", "renewed": true]

    /// What's said each second: the modifier keys held, as the Mac Pro names them, and that the button is still
    /// down. Neither stands for the other: the Mac Pro counts each by itself.
    static func said(pressed: Bool, mods: [String]) -> [[String: Any]] {
        var words = [[String: Any]]()
        if !mods.isEmpty { words.append(["op": "mods", "mods": mods]) }
        if pressed { words.append(["op": "hold"]) }
        return words
    }

    /// What ends when the last finger lifts from the trackpad.
    struct Lift: Equatable {
        /// The button held for a drag is let go.
        var release: Bool
        /// A scroll may glide on (a flick).
        var flick: Bool
        /// It may have been a tap: a click, if it was quick and stayed where it was.
        var tap: Bool
    }

    /// [dragging]: the button is held for a drag. [scrolled]: two fingers scrolled since the first one touched.
    /// A drag is always let go, also one a second finger joined (which scrolls): nothing else would let go of it.
    static func lift(dragging: Bool, scrolled: Bool) -> Lift {
        return Lift(release: dragging, flick: scrolled, tap: !dragging && !scrolled)
    }
}
