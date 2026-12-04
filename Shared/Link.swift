import Foundation

/// One end of a direct line, once both ends have proved they hold the remote key: whole messages in and out, each
/// sealed (Wire.swift) and sent as a frame, a four-byte length (big-endian) and then that many bytes. `asPhone` and
/// `asMac` exchange the greetings over a fresh connection and give back a Link only when the other end's proof
/// holds.
///
/// `send` may be called from any thread. `next` is for one reading thread. `close` from any.
final class Link {
    enum Got { case message([UInt8]), nothing, ended }

    private let socket: Socket
    private var sealOut: Wire.Seal
    private var sealIn: Wire.Seal
    private let sending = NSLock()
    /// What has arrived and isn't yet a whole frame.
    private var arrived: [UInt8]

    private init(_ socket: Socket, out: Wire.Seal, in sealIn: Wire.Seal, arrived: [UInt8]) {
        self.socket = socket
        self.sealOut = out
        self.sealIn = sealIn
        self.arrived = arrived
    }

    private static func frame(_ body: [UInt8]) -> [UInt8] {
        let n = UInt32(body.count)
        return [UInt8(truncatingIfNeeded: n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8),
                UInt8(truncatingIfNeeded: n)] + body
    }

    /// The next whole frame's body, reading for [timeout] seconds at most. A frame longer than [longest] ends the
    /// line: nothing honest sends one.
    private static func read(_ socket: Socket, _ arrived: inout [UInt8], timeout: Double, longest: Int) -> Got {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            if arrived.count >= 4 {
                let n = Int(arrived[0]) << 24 | Int(arrived[1]) << 16 | Int(arrived[2]) << 8 | Int(arrived[3])
                if n > longest { return .ended }
                if arrived.count >= 4 + n {
                    let body = Array(arrived[4..<(4 + n)])
                    arrived.removeFirst(4 + n)
                    return .message(body)
                }
            }
            let left = end - ProcessInfo.processInfo.systemUptime
            if left <= 0 { return .nothing }
            switch socket.read(upTo: 65536, timeout: left) {
            case .bytes(let more): arrived += more
            case .nothing: return .nothing
            case .ended: return .ended
            }
        }
    }

    /// The phone's side of the greetings, over a connection just made; nil when the other end didn't prove within
    /// [timeout] seconds that it has [key].
    static func asPhone(_ socket: Socket, key: [UInt8], timeout: Double) -> Link? {
        let mine = randomBytes(Wire.nonceSize)
        var arrived = [UInt8]()
        guard socket.write(frame(Wire.hello(mine))),
              case .message(let welcome) = read(socket, &arrived, timeout: timeout, longest: Wire.welcomeSize),
              let theirs = Wire.readWelcome(welcome, key: key, clientNonce: mine),
              socket.write(frame(Wire.confirm(key: key, clientNonce: mine, serverNonce: theirs))) else { return nil }
        let seals = Wire.seals(key: key, clientNonce: mine, serverNonce: theirs)
        return Link(socket, out: seals.toServer, in: seals.toClient, arrived: arrived)
    }

    /// The Mac Pro's side of the greetings, over a connection just accepted; nil when the other end didn't prove
    /// within [timeout] seconds that it has [key].
    static func asMac(_ socket: Socket, key: [UInt8], timeout: Double) -> Link? {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        let mine = randomBytes(Wire.nonceSize)
        var arrived = [UInt8]()
        guard case .message(let hello) = read(socket, &arrived, timeout: timeout, longest: Wire.helloSize),
              let theirs = Wire.readHello(hello),
              socket.write(frame(Wire.welcome(key: key, clientNonce: theirs, serverNonce: mine))),
              case .message(let confirm) = read(socket, &arrived, timeout: end - ProcessInfo.processInfo.systemUptime,
                                                longest: Wire.confirmSize),
              Wire.readConfirm(confirm, key: key, clientNonce: theirs, serverNonce: mine) else { return nil }
        let seals = Wire.seals(key: key, clientNonce: theirs, serverNonce: mine)
        return Link(socket, out: seals.toClient, in: seals.toServer, arrived: arrived)
    }

    /// Sends [message]; false when it's longer than `Wire.longest` (nothing is sent, the line stays good) or the
    /// connection wouldn't take it (the line is closed then: part of a message may have gone).
    func send(_ message: [UInt8]) -> Bool {
        guard message.count <= Wire.longest else { return false }
        sending.lock()
        defer { sending.unlock() }
        if socket.write(Link.frame(sealOut.seal(message))) { return true }
        socket.close()
        return false
    }

    /// The next message, waiting [timeout] seconds at most. `.ended` when the connection is over or a record
    /// didn't open (it was tampered with, or the other end isn't who it was): the line is closed then.
    func next(timeout: Double) -> Got {
        switch Link.read(socket, &arrived, timeout: timeout, longest: Wire.longest + Wire.tagSize) {
        case .nothing: return .nothing
        case .ended: return .ended
        case .message(let record):
            guard let message = sealIn.open(record) else { socket.close(); return .ended }
            return .message(message)
        }
    }

    func close() { socket.close() }
}
