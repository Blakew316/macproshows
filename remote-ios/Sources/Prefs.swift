import Foundation

// What the Settings page keeps, and what the trackpad makes of it. The choices are kept in the phone's own
// defaults under the names here (the pages read and write them by those names); the sums are the trackpad's.
// Nothing here needs an iPhone: Tests/PhoneTests.swift runs anywhere.

/// The names the Settings page's choices are kept under.
enum Prefs {
    /// A row of shortcut keys above the trackpad. Off, until it's wanted.
    static let strip = "strip"
    /// Escape and the modifier keys in the trackpad's bottom edge. On.
    static let modifierKeys = "modifierKeys"
    /// The keyboard button, at the top of the Mac page. On.
    static let keyboardButton = "keyboardButton"
    /// Whether the keys in the trackpad's edge are up, or flicked away. It's kept from one day to the next.
    static let edgeOpen = "edgeOpen"
    /// The tracking speed, from 0 (slowest) to 1.
    static let speed = "trackingSpeed"
    /// The page moves with the fingers that scroll it. On.
    static let natural = "naturalScrolling"
    /// The panel asks for the Mac Pro's password by itself when it's locked. On.
    static let askPassword = "askPassword"

    /// Whether the panel asks for the password by itself: it does, until that's turned off.
    static func asksPassword(_ kept: UserDefaults = .standard) -> Bool {
        return kept.object(forKey: askPassword) as? Bool ?? true
    }

    /// For pictures from the simulator (remote-ios/shots.sh): what `-show` asks to see on the Mac page, as
    /// choices to stand in for the ones kept, for that launch only. "strip" puts the strip there, "closed" has
    /// the edge's keys flicked away, "bare" leaves only the trackpad; several go together with commas. Without
    /// `-show` ([show] nil) nothing stands in for anything.
    static func posed(_ show: String?) -> [String: Any] {
        guard let show else { return [:] }
        let asked = Set(show.split(separator: ",").map(String.init))
        let bare = asked.contains("bare")
        return [strip: asked.contains("strip"), modifierKeys: !bare, keyboardButton: !bare, edgeOpen: !asked.contains("closed")]
    }
}

/// How far the Mac Pro's pointer and pages go for what the fingers do on the trackpad.
enum Tracking {
    /// The tracking speed the app starts with: the pointer goes as it did before there was a choice.
    static let usual = 0.5

    /// What the tracking speed [setting] (0 to 1, and no further) multiplies the pointer's travel by: a half at
    /// the slowest, one at the usual, two at the fastest.
    static func factor(_ setting: Double) -> Double {
        return 0.5 * pow(4, min(max(setting, 0), 1))
    }

    /// How many points the pointer goes for each point a finger does, in a stroke of [stroke] points since the
    /// last one: faster strokes go further, as on a Mac's trackpad, up to a point.
    static func gain(stroke: Double, setting: Double) -> Double {
        return (1.6 + min(stroke, 40) * 0.09) * factor(setting)
    }

    /// What two fingers moving [by] points scroll the Mac Pro's page: with them when the scrolling is [natural]
    /// (the page follows the fingers, as an iPhone's does), else against them, as a mouse's wheel does.
    static func scroll(_ by: Double, natural: Bool) -> Double {
        return by * (natural ? 2 : -2)
    }
}
