import Foundation

// How the phone judges its lines to the Mac Pro, and what it says of them: which way its commands go, what the
// status chip reads, when a silent line is given up on, how long before a dead one is tried again. Hub.swift does
// the connecting; this only decides. Nothing here needs an iPhone: Tests/PhoneTests.swift runs anywhere.

/// What the status chip says, and how good the news is.
struct Standing: Equatable {
    enum Level { case good, waiting, bad }
    var words: String
    var level: Level

    /// [settled]: something has answered since the app came to the front (the Mac Pro, or the meeting point), or
    /// failed to. [reached]: the meeting point answered last time. [online]: the Mac Pro is there, by whichever way.
    static func of(configured: Bool, settled: Bool, reached: Bool, online: Bool, locked: Bool) -> Standing {
        if !configured { return Standing(words: "No remote key", level: .bad) }
        // (At home the Mac Pro is reached directly, whether or not the meeting point is.)
        if online { return Standing(words: locked ? "Mac Pro is locked" : "Mac Pro", level: .good) }
        // (Just opened or brought back, nothing is known yet: that isn't the Mac Pro being off.)
        if !settled { return Standing(words: "Connecting…", level: .waiting) }
        if !reached { return Standing(words: "No connection", level: .bad) }
        return Standing(words: "Mac Pro is off", level: .waiting)
    }
}

/// The way the phone's commands go at the moment.
enum Way: String {
    /// Straight to the Mac Pro, on the home network.
    case direct
    /// Through the Mac Studio's meeting point, down a line kept open.
    case meeting
    /// Through the meeting point, a request for each thing (its open line is down).
    case asking
    /// No way at all.
    case down

    /// [direct]: the direct line is up. [live]: the meeting point's open line is. [reached]: it answered last time.
    static func now(direct: Bool, live: Bool, reached: Bool) -> Way {
        if direct { return .direct }
        if live { return .meeting }
        return reached ? .asking : .down
    }

    /// As the Mac Pro's sheet says it.
    var words: String {
        switch self {
        case .direct: return "Connected on this network"
        case .meeting: return "Connected through the Mac Studio"
        case .asking: return "Connected through the Mac Studio, slowly"
        case .down: return "No connection"
        }
    }

    /// How the Mac Pro is reached just now, as its sheet and the Settings page say it: the [way], and how long a
    /// ping takes there and back ([delay], in milliseconds, when it's known); or why it isn't reached. [settled]
    /// as Standing has it: until then it isn't known whether it's reached.
    static func line(configured: Bool, settled: Bool, reached: Bool, online: Bool, way: Way, delay: Int?) -> String {
        if !configured { return "This build has no remote key" }
        if !online, !settled { return "Connecting…" }
        if !online { return reached ? "Not answering" : "No connection to the Mac Studio" }
        return [way.words, delay.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// When a line is taken for dead (it has gone quiet, or the phone has changed networks under it), and how soon a
/// dead one is tried again.
enum Quiet {
    /// Whether a line that said it speaks every [beat] seconds, and has said nothing for [silence], is dead.
    /// The Mac Pro judges its own line to the meeting point the same way (Sources/Remote.swift, watch()).
    static func dead(silence: Double, beat: Double) -> Bool {
        return beat > 0 && silence > max(4, 4 * beat)
    }

    /// How long to wait before trying again, after [failures] tries in a row came to nothing.
    static func pause(after failures: Int) -> Double {
        let pauses = [0.3, 1, 2, 3]
        return pauses[min(max(failures, 0), pauses.count - 1)]
    }

    /// Whether the phone has moved to another network: it was on [old] (nil: not known yet) and is on [new], each
    /// the kind of network its traffic goes by ("wifi", "cellular"; "" for none at all). Lines made on the old one
    /// are dead whatever they look like, and are made again at once on the new, not when their silence shows it.
    static func moved(from old: String?, to new: String) -> Bool {
        guard let old else { return false }
        return new != old && !new.isEmpty
    }
}
