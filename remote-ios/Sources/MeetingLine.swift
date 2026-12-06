import Foundation

/// The phone's open line to the Mac Studio's meeting point (relay/remote.py there, GET /phone/ws): a WebSocket the
/// phone's commands go down as they're made, and the Mac Pro's state comes back along as it changes. The way to the
/// Mac Pro from anywhere; at home the direct line is used instead when it's up (Hub.swift).
///
/// The meeting point says how often it speaks when it has nothing to say ("beat"). A line silent for four of those
/// is dead, whatever iOS thinks of it (a router forgot the line): it's ended here and made again at once, where
/// waiting for iOS to notice takes a long while. One that won't come up is tried again after a pause that grows
/// (Route.swift decides both). When the phone moves to another network the Hub says so, and the line is made again
/// without waiting for the silence.
///
/// Everything here happens on the main thread; `tick` is called each second while the app is in front.
final class MeetingLine {
    /// What the meeting point said of the Mac Pro: whether it's there, and its state when that came with it.
    var onWord: ((_ online: Bool?, _ state: Any?) -> Void)?
    /// The line came up (true) or went (false).
    var onLive: ((Bool) -> Void)?
    /// A command that turned out not to have gone (the line failed under it).
    var onLost: (([String: Any]) -> Void)?

    /// Whether there's a line to send down right now.
    private(set) var live = false
    /// A ping's trip to the Mac Pro and back through the meeting point as last timed, in seconds.
    private(set) var delay: Double?

    private let request: URLRequest
    private let session: URLSession
    private var socket: URLSessionWebSocketTask?
    /// Counts the lines made, so that nothing from one that was given up on is taken for the next one's.
    private var generation = 0
    private var running = false
    private var failures = 0
    private var opened = 0.0
    private var heard = 0.0
    private var beat = 0.0
    private var pinged = 0.0

    /// [request]: one for the meeting point's /phone/ws, with the key on it. nil when the address isn't one.
    init?(_ request: URLRequest, session: URLSession) {
        guard let address = request.url?.absoluteString, address.hasPrefix("http"),
              let url = URL(string: "ws" + address.dropFirst("http".count)) else { return nil }
        var r = request
        r.url = url
        self.request = r
        self.session = session
    }

    private func now() -> Double { return ProcessInfo.processInfo.systemUptime }

    func start() {
        guard !running else { return }
        running = true
        failures = 0
        connect()
    }

    func stop() {
        running = false
        end()
    }

    /// Tries now, not after the pause (the app came forward).
    func hurry() {
        if running, socket == nil { connect() }
    }

    /// The phone has moved to another network: a line made on the old one is dead, whatever it looks like. It's
    /// ended now, not when its silence shows it, and made again at once.
    func again() {
        guard running else { return }
        end()
        failures = 0
        connect()
    }

    /// Each second: a line gone silent is given up on, one that never came up too, and the way round is timed.
    func tick() {
        guard running, socket != nil else { return }
        let t = now()
        if !live {
            if t - opened > 8 { lost() }
        } else if Quiet.dead(silence: t - heard, beat: beat) {
            lost()
        } else if t - pinged >= 5 {
            pinged = t
            _ = send(["op": "ping", "t": t])
        }
    }

    /// Sends [body] down the line; false when there's none: the caller sends another way.
    func send(_ body: [String: Any]) -> Bool {
        guard live, let ws = socket, JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body), let text = String(data: data, encoding: .utf8) else { return false }
        let me = generation
        ws.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.onLost?(body)
                if me == self.generation { self.lost() }
            }
        }
        return true
    }

    private func connect() {
        guard running, socket == nil else { return }
        generation += 1
        let me = generation
        let ws = session.webSocketTask(with: request)
        socket = ws
        opened = now()
        ws.resume()
        receive(ws, me)
    }

    private func receive(_ ws: URLSessionWebSocketTask, _ me: Int) {
        ws.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, me == self.generation else { return }
                switch result {
                case .failure:
                    self.lost()
                case .success(let message):
                    self.heard = self.now()
                    self.failures = 0
                    if !self.live {
                        self.live = true
                        self.onLive?(true)
                    }
                    if case .string(let text) = message,
                       let said = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] { self.take(said) }
                    self.receive(ws, me)
                }
            }
        }
    }

    private func take(_ said: [String: Any]) {
        if let every = (said["beat"] as? NSNumber)?.doubleValue { beat = every }
        if let sent = (said["pong"] as? NSNumber)?.doubleValue {
            delay = now() - sent
        } else {
            onWord?(said["online"] as? Bool, said["state"])
        }
    }

    /// The line failed, or was given up on: ended, and made again after the pause its failures have earned.
    private func lost() {
        let pause = Quiet.pause(after: failures)
        failures += 1
        end()
        let me = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
            guard let self, me == self.generation else { return }
            self.connect()
        }
    }

    private func end() {
        generation += 1
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        delay = nil
        beat = 0
        if live {
            live = false
            onLive?(false)
        }
    }
}
