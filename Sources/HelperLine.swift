import Foundation

/// One connection to a helper's socket (Woodruff Watch Control's, or the Woodruff Watch Pointer's before it): lines
/// out, and for the few commands that are answered, a line back. It connects when there's something to send and
/// connects again by itself when the helper has been started again. A command is of its moment, so nothing is
/// kept to send later: when no helper is listening, `send` says so at once and that's the end of it. Starting the
/// helper is ControlLink's business.
///
/// For one thread at a time (ControlLink gives each line a queue of its own). Nothing here needs a Mac:
/// Tests/HelperTests.swift runs it against the helper's own code anywhere.
final class HelperLine {
    private let path: String
    private var socket: Socket?
    /// What has arrived and isn't yet a whole line.
    private var arrived = [UInt8]()

    init(path: String) {
        self.path = path
    }

    /// Sends [lines], a command each; false when no helper took them.
    @discardableResult
    func send(_ lines: [String]) -> Bool {
        guard !lines.isEmpty else { return true }
        let bytes = Array((lines.joined(separator: "\n") + "\n").utf8)
        // Twice at most: a connection to a helper that has since been started again fails on its first use.
        for _ in 0..<2 {
            if socket == nil {
                socket = Socket.connect(path: path)
                arrived = []
            }
            guard let s = socket else { return false }
            if s.write(bytes) { return true }
            close()
        }
        return false
    }

    /// Sends [line] and gives the helper's answer, waiting [timeout] seconds at most; nil when none came. The
    /// connection is closed then, so that an answer that comes late is never taken for the next one's.
    func ask(_ line: String, timeout: Double) -> String? {
        // Whatever the helper said that nobody waited for is thrown away first: it isn't this question's answer.
        arrived = []
        while let s = socket, case .bytes = s.read(upTo: 65536, timeout: 0) {}
        guard send([line]), let s = socket else { return nil }
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            if let at = arrived.firstIndex(of: 10) {
                let answer = String(decoding: arrived[..<at], as: UTF8.self)
                arrived.removeSubrange(...at)
                return answer
            }
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0, arrived.count < 1 << 20, case .bytes(let more) = s.read(upTo: 65536, timeout: left) else {
                close()
                return nil
            }
            arrived += more
        }
    }

    func close() {
        socket?.close()
        socket = nil
        arrived = []
    }
}
