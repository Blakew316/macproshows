import Foundation

/// When the keyboard panel asks for the Mac Pro's password by itself (Keyboard.swift does the asking; this only
/// decides, and needs no iPhone: Tests/PhoneTests.swift runs it anywhere).
///
/// It asks when the Mac Pro is both there and locked, once for each time it locks. Never of a Mac Pro that isn't
/// there, whatever was last heard of it: the meeting point keeps its last state, and a password typed then goes
/// nowhere. A line that drops and comes straight back is the same occasion and isn't asked again; a Mac Pro back
/// after longer has likely slept and woken, and is. A lock this phone asked for itself a moment ago isn't asked
/// about at all: whoever locked it doesn't want straight back in.
struct PasswordOffer {
    /// How long a Mac Pro has to be away before its coming back is a new occasion to ask, in seconds.
    static let gone = 30.0
    /// How long after this phone locked it (or put its display out) a lock is taken for the phone's own doing.
    static let own = 15.0

    /// The panel has already asked (or held back on purpose), this time the Mac Pro locked.
    private var made = false
    /// When the Mac Pro was first found not to be there; nil while it is.
    private var away: Double?
    /// When this phone last asked the Mac Pro to lock, or its display to go dark.
    private var putAway: Double?

    /// This phone is asking the Mac Pro to lock, or its display to go dark, at [now].
    mutating func phoneLocked(at now: Double) {
        putAway = now
    }

    /// The Mac Pro as it stands at [now] (any clock in seconds that keeps going while the phone sleeps): [there]
    /// or not, its screen [locked] or not. True when the panel should come up for its password now.
    mutating func ask(there: Bool, locked: Bool, at now: Double) -> Bool {
        guard there else {
            // (What's heard of its lock while it's away is only what it last said: nothing is made of it.)
            if away == nil { away = now }
            return false
        }
        if let since = away, now - since >= PasswordOffer.gone { made = false }
        away = nil
        guard locked else { made = false; return false }
        guard !made else { return false }
        made = true
        if let asked = putAway, now - asked < PasswordOffer.own { return false }
        return true
    }
}
