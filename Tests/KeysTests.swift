import Foundation

// What the Mac Pro's keys are called and what macOS calls them (Sources/Keys.swift).

func keysTests() {
    test("Keys: the keys the phone names have their codes") {
        let want: [String: Int] = ["return": 36, "escape": 53, "space": 49, "tab": 48, "delete": 51, "forwardDelete": 117,
                                   "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119,
                                   "pageUp": 116, "pageDown": 121, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96,
                                   "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111]
        for (name, code) in want { equal(Keys.code(name), code, name) }
    }

    test("Keys: a letter, a digit and a mark are keys by what they type") {
        let want: [String: Int] = ["a": 0, "z": 6, "q": 12, "c": 8, "1": 18, "0": 29, "/": 44, "`": 50, ",": 43, ".": 47,
                                   "[": 33, "-": 27, "=": 24, " ": 49]
        for (name, code) in want { equal(Keys.code(name), code, name) }
        equal(Keys.code("A"), 0, "a capital is its letter's key")
        equal(Keys.code("?"), 44, "and a mark the key it's on")
    }

    test("Keys: what isn't a key has no code") {
        for name in ["", "nonsense", "é", "f99", "ab", "playPause"] { check(Keys.code(name) == nil, name) }
    }

    test("Keys: the modifier keys' flags") {
        equal(Keys.flags(["command"]), 0x100000)
        equal(Keys.flags(["shift", "command"]), 0x120000)
        equal(Keys.flags(["control", "option"]), 0xc0000)
        equal(Keys.flags([String]()), 0)
        equal(Keys.flags(nil), 0)
        equal(Keys.flags("command"), 0, "only a list is one")
        equal(Keys.flags(["nonsense", 7, "shift"] as [Any]), 0x20000, "what isn't a modifier is passed over")
    }

    test("Keys: arrow and function keys carry the marks macOS gives them") {
        for arrow in 123...126 { equal(Keys.marks(arrow), 0xa00000, "\(arrow)") }
        for other in [122, 96, 111, 115, 119, 116, 121, 117] { equal(Keys.marks(other), 0x800000, "\(other)") }
        for plain in [0, 36, 49, 51, 53] { equal(Keys.marks(plain), 0, "\(plain)") }
    }

    test("Keys: the media keys") {
        let want: [String: Int] = ["volumeUp": 0, "volumeDown": 1, "brightnessUp": 2, "brightnessDown": 3, "mute": 7,
                                   "playPause": 16, "next": 17, "previous": 18, "keyboardBrighter": 21, "keyboardDimmer": 22]
        for (name, key) in want { equal(Keys.aux(name), key, name) }
        for name in ["f1", "a", "", "return"] { check(Keys.aux(name) == nil, name) }
    }

    test("Keys: a character typed is its key on an American keyboard, with Shift when it needs it") {
        equal(Keys.strike("a"), Keys.Strike(code: 0, shift: false))
        equal(Keys.strike("A"), Keys.Strike(code: 0, shift: true))
        equal(Keys.strike("1"), Keys.Strike(code: 18, shift: false))
        equal(Keys.strike("!"), Keys.Strike(code: 18, shift: true))
        equal(Keys.strike("?"), Keys.Strike(code: 44, shift: true))
        equal(Keys.strike(" "), Keys.Strike(code: 49, shift: false))
        equal(Keys.strike("~"), Keys.Strike(code: 50, shift: true))
        equal(Keys.strike("\""), Keys.Strike(code: 39, shift: true))
        check(Keys.strike("é") == nil, "é")
        check(Keys.strike("😀") == nil, "a face")
    }

    test("Keys: each key of an American keyboard, row by row, is the code Apple gives it") {
        // Apple's numbers (kVK_ANSI_* in Carbon's Events.h) follow no order a slip would show up in: 5 is 0x17
        // and 6 is 0x16. So every one is checked, written here by the keyboard's rows and in Apple's hex.
        let rows: [(String, [Int])] = [
            ("`1234567890-=", [0x32, 0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1a, 0x1c, 0x19, 0x1d, 0x1b, 0x18]),
            ("qwertyuiop[]\\", [0x0c, 0x0d, 0x0e, 0x0f, 0x11, 0x10, 0x20, 0x22, 0x1f, 0x23, 0x21, 0x1e, 0x2a]),
            ("asdfghjkl;'", [0x00, 0x01, 0x02, 0x03, 0x05, 0x04, 0x26, 0x28, 0x25, 0x29, 0x27]),
            ("zxcvbnm,./", [0x06, 0x07, 0x08, 0x09, 0x0b, 0x2d, 0x2e, 0x2b, 0x2f, 0x2c])]
        for (keys, codes) in rows {
            equal(keys.count, codes.count, keys)
            for (key, code) in zip(keys, codes) { equal(Keys.strike(key), Keys.Strike(code: code, shift: false), String(key)) }
        }
        let shifted: [(String, String)] = [("~!@#$%^&*()_+", "`1234567890-="), ("{}|", "[]\\"), (":\"", ";'"), ("<>?", ",./")]
        for (with, without) in shifted {
            for (a, b) in zip(with, without) {
                equal(Keys.strike(a), Keys.strike(b).map { Keys.Strike(code: $0.code, shift: true) }, String(a))
            }
        }
    }

    test("Keys: every key that types has one code, and every code one key") {
        // A slip in the table (a code written twice) would send one key for another.
        var seen = [Int: Character]()
        for c in "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./` " {
            guard let s = Keys.strike(c) else { check(false, "no key for \(c)"); continue }
            check(seen[s.code] == nil, "\(c) and \(seen[s.code] ?? " ") share \(s.code)")
            seen[s.code] = c
            check(!s.shift, "\(c) needs no Shift")
        }
        equal(seen.count, 48)
    }

    test("Keys: the keys that open something of macOS's") {
        equal(Keys.app("missionControl"), "Mission Control")
        equal(Keys.app("launchpad"), "Launchpad")
        check(Keys.app("a") == nil)
    }
}
