import Foundation

// What the Mac Pro and the Mac Studio tell the phone, as the phone reads it: the Mac Pro's state (written by
// Sources/Remote.swift there), and the library the Watch and Search pages show. Nothing here needs an iPhone:
// Tests/PhoneTests.swift reads the state the Mac Pro's app sends, anywhere.

/// A text box on the Mac Pro that has the focus: its name, what's in it.
struct TypingBox: Decodable, Equatable {
    var label: String?
    var text: String?
    var secure: Bool?
}

/// Where the Mac Pro listens on the home network, for the direct line (Shared/Direct.swift): its addresses there,
/// the likeliest first.
struct DirectWay: Decodable, Equatable {
    var port: Int
    var hosts: [String]
}

/// The Mac Pro, as it last said. Everything but `playing` may be missing: a Mac Pro with the app before this one
/// says nothing of its lock, its sleep, or where it listens.
struct MacState: Decodable, Equatable {
    var typing: TypingBox?
    var playing = false
    var title: String?
    var titleID: String?
    var pos: Double?
    var dur: Double?
    var paused: Bool?
    var volume: Int?
    var volumeKind: String?   // "mac": the Mac's own sound; "film": the film's (the Mac's can't be set)
    var muted: Bool?
    /// Something there can move the pointer (this build's helper, or the one before it).
    var pointer: Bool?
    /// This build's helper has macOS's Accessibility permission, so modifier and media keys arrive too.
    var control: Bool?
    /// The helper is running at all.
    var helper: Bool?
    var locked: Bool?
    /// Its display is dark (the Mac itself awake: one that's asleep says nothing).
    var asleep: Bool?
    var stayAwake: Bool?
    /// The app in front there.
    var app: String?
    var build: Int?
    /// It wakes when the network calls it; nil when macOS didn't say.
    var womp: Bool?
    var direct: DirectWay?
    /// The screens it sees, each in a few words ("SNY 1920×1080 60 Hz"); none when it sees none. nil from a
    /// Woodruff Watch before it looked for them, which can't look for them again either (DisplayWake.swift).
    var screens: [String]?

    /// The state in [any], as it comes off the direct line or the meeting point's live line (already read from
    /// JSON). nil for what isn't one, the meeting point's {} for a Mac Pro it has never met included.
    static func read(_ any: Any?) -> MacState? {
        guard let said = any as? [String: Any], JSONSerialization.isValidJSONObject(said),
              let data = try? JSONSerialization.data(withJSONObject: said) else { return nil }
        return try? JSONDecoder().decode(MacState.self, from: data)
    }
}

struct Item: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String
    var title: String
    var year: Int?
    var poster: String?
    var backdrop: String?
    var overview: String?
    var file: String?
    var pos: Double?
    var dur: Double?
    var added: String?
}

struct Going: Decodable, Identifiable, Hashable {
    var file: String
    var titleID: String
    var label: String
    var pos: Double
    var dur: Double
    var id: String { file }
}

struct LibraryList: Decodable {
    var movies: [Item] = []
    var shows: [Item] = []
    var `continue`: [Going]? = []
}

struct EpisodeItem: Decodable, Identifiable, Hashable {
    var file: String
    var label: String
    var season: Int
    var number: Int?
    var name: String
    var pos: Double?
    var dur: Double?
    var id: String { file }
}
