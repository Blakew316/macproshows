import Foundation

// How the phone's commands are made ready to go (Hub.swift sends them): the trackpad's travel added up into moves
// the Mac Pro's pointer can make, and the order things go in when they can only go by request. Nothing here needs
// an iPhone: Tests/PhoneTests.swift runs anywhere.

/// The trackpad's moves and scrolls, added up until they're sent. The Mac Pro's pointer goes by whole points, so
/// what's less than one is kept and goes with the next: a slow stroke comes to all it adds up to.
struct Travel {
    private var moveX = 0.0, moveY = 0.0, scrollX = 0.0, scrollY = 0.0

    mutating func move(_ dx: Double, _ dy: Double) {
        moveX += dx
        moveY += dy
    }

    mutating func scroll(_ dx: Double, _ dy: Double) {
        scrollX += dx
        scrollY += dy
    }

    /// The commands for what has been added up, the move before the scroll, and that much taken off. None while
    /// it comes to less than half a point of move and less than a point of scroll.
    mutating func take() -> [[String: Any]] {
        var made = [[String: Any]]()
        if abs(moveX) >= 0.5 || abs(moveY) >= 0.5 {
            made.append(["op": "move", "dx": moveX.rounded(), "dy": moveY.rounded()])
            moveX -= moveX.rounded()
            moveY -= moveY.rounded()
        }
        if abs(scrollX) >= 1 || abs(scrollY) >= 1 {
            made.append(["op": "scroll", "dx": scrollX.rounded(), "dy": scrollY.rounded()])
            scrollX -= scrollX.rounded()
            scrollY -= scrollY.rounded()
        }
        return made
    }
}

/// What goes to the Mac Pro by request, while neither of the phone's lines is up. One request is on its way at a
/// time, and everything made meanwhile goes together in the next, in the order it was made. Requests sent side by
/// side arrive in any order: a click before the move that came before it, the letters of a word shuffled.
struct Outbox {
    private var waiting = [[String: Any]]()
    private var asks = false
    /// A request is on its way.
    private(set) var busy = false

    /// [command] waits its turn (a batch, as the commands in it). [ask]: the Mac Pro's state is wanted after it.
    mutating func add(_ command: [String: Any], ask: Bool) {
        waiting += (command["batch"] as? [[String: Any]]) ?? [command]
        asks = asks || ask
    }

    /// What the next request carries (a batch of everything waiting), and whether the state is wanted after it;
    /// nil while one is on its way or nothing waits. A request is on its way from here until `done`.
    mutating func next() -> (body: [String: Any], ask: Bool)? {
        guard !busy, !waiting.isEmpty else { return nil }
        let going = (body: ["batch": waiting] as [String: Any], ask: asks)
        waiting = []
        asks = false
        busy = true
        return going
    }

    /// The request that was on its way has been answered, or given up on.
    mutating func done() {
        busy = false
    }

    /// A line has come up: everything still waiting, as a batch to go down it instead (ahead of whatever is made
    /// next, so the order holds); nil when nothing waits. What's already on its way by request stays on its way.
    mutating func drain() -> [String: Any]? {
        guard !waiting.isEmpty else { return nil }
        let going: [String: Any] = ["batch": waiting]
        waiting = []
        asks = false
        return going
    }
}
