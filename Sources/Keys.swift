import Foundation

/// What the Mac Pro's keys are called (by the phone, in its commands) and what macOS calls them: a key's virtual
/// key code, the modifier keys' flags, the media keys' numbers. The helper that strikes them (control/control.c)
/// knows only the numbers, so a key can be added or renamed here without touching it. The codes are the American
/// keyboard's: where another layout puts a letter elsewhere, the character still arrives (it's sent with the key),
/// but a shortcut such as Command-Z lands on the key an American keyboard has Z on.
///
/// Nothing here needs a Mac: Tests/KeysTests.swift runs anywhere.
enum Keys {
    /// A key that types a character, and whether Shift is held for it.
    struct Strike: Equatable {
        let code: Int
        let shift: Bool
    }

    static let shift: UInt = 0x20000
    static let control: UInt = 0x40000
    static let option: UInt = 0x80000
    static let command: UInt = 0x100000
    private static let modifiers: [String: UInt] = ["shift": shift, "control": control, "option": option, "command": command]

    /// The keys that type nothing.
    private static let named: [String: Int] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "forwardDelete": 117, "help": 114,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageUp": 116, "pageDown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90]

    /// The keys that type something: the code, what it types, and what it types with Shift.
    private static let typing: [(Int, Character, Character)] = [
        (0, "a", "A"), (1, "s", "S"), (2, "d", "D"), (3, "f", "F"), (4, "h", "H"), (5, "g", "G"), (6, "z", "Z"),
        (7, "x", "X"), (8, "c", "C"), (9, "v", "V"), (11, "b", "B"), (12, "q", "Q"), (13, "w", "W"), (14, "e", "E"),
        (15, "r", "R"), (16, "y", "Y"), (17, "t", "T"), (18, "1", "!"), (19, "2", "@"), (20, "3", "#"), (21, "4", "$"),
        (22, "6", "^"), (23, "5", "%"), (24, "=", "+"), (25, "9", "("), (26, "7", "&"), (27, "-", "_"), (28, "8", "*"),
        (29, "0", ")"), (30, "]", "}"), (31, "o", "O"), (32, "u", "U"), (33, "[", "{"), (34, "i", "I"), (35, "p", "P"),
        (37, "l", "L"), (38, "j", "J"), (39, "'", "\""), (40, "k", "K"), (41, ";", ":"), (42, "\\", "|"), (43, ",", "<"),
        (44, "/", "?"), (45, "n", "N"), (46, "m", "M"), (47, ".", ">"), (50, "`", "~")]

    private static let strikes: [Character: Strike] = {
        var all: [Character: Strike] = [" ": Strike(code: 49, shift: false)]
        for (code, plain, shifted) in typing {
            all[plain] = Strike(code: code, shift: false)
            all[shifted] = Strike(code: code, shift: true)
        }
        return all
    }()

    /// The media keys (macOS's NX_KEYTYPE numbers), which aren't keys with codes.
    private static let media: [String: Int] = [
        "volumeUp": 0, "volumeDown": 1, "brightnessUp": 2, "brightnessDown": 3, "mute": 7, "eject": 14, "playPause": 16,
        "next": 17, "previous": 18, "fastForward": 19, "rewind": 20, "keyboardBrighter": 21, "keyboardDimmer": 22]

    /// The keys macOS marks as function keys (the arrows as keypad keys too): F1 to F20, and the block above the
    /// arrows.
    private static let function: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64,
                                             79, 80, 90, 114, 115, 116, 117, 119, 121]

    /// The key the phone calls [name]: a named key ("return", "f5", "pageUp"), or the key a character is on ("c",
    /// "/", and "C" and "?" as the same keys). nil for what isn't a key.
    static func code(_ name: String) -> Int? {
        if let code = named[name] { return code }
        return name.count == 1 ? strikes[Character(name)]?.code : nil
    }

    /// The key that types [character] on an American keyboard; nil when none does (an accent, a face).
    static func strike(_ character: Character) -> Strike? {
        return strikes[character]
    }

    /// The flags of the modifier keys in [list], as the phone names them: ["command", "shift"]. What isn't a
    /// list, or isn't a modifier's name, counts for nothing.
    static func flags(_ list: Any?) -> UInt {
        guard let names = list as? [Any] else { return 0 }
        return names.reduce(0) { $0 | (modifiers[$1 as? String ?? ""] ?? 0) }
    }

    /// The marks macOS puts on a key's events besides the modifiers held: on the arrows and the function keys.
    static func marks(_ code: Int) -> UInt {
        if (123...126).contains(code) { return 0xa00000 }
        return function.contains(code) ? 0x800000 : 0
    }

    /// The media key the phone calls [name] ("playPause", "brightnessUp"); nil when it isn't one.
    static func aux(_ name: String) -> Int? {
        return media[name]
    }

    /// The part of macOS a key opens, as `open -a` takes it: the keys a Mac's keyboard has for Mission Control and
    /// Launchpad.
    static func app(_ name: String) -> String? {
        return ["missionControl": "Mission Control", "launchpad": "Launchpad"][name]
    }
}
