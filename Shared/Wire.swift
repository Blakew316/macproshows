import Foundation

/// The direct line's protocol ("WR1"): how the phone and the Mac Pro, on the same home network, prove to each other
/// that they hold the remote key and then keep what passes between them private and untampered. It carries the
/// trackpad, every key typed and the password that unlocks the Mac Pro, so it's never sent in the clear, home
/// network or not. (From anywhere else the phone goes through the meeting point, relay/remote.py, over HTTPS.)
///
/// The greetings, each sent as one frame (Link.swift):
///
///     phone → Mac Pro   "WR1" 1, a random 16-byte number Nc
///     Mac Pro → phone   "WR1" 2, its own random number Ns, HMAC(key, "WR1 server" Nc Ns)
///     phone → Mac Pro   "WR1" 3, HMAC(key, "WR1 client" Nc Ns)
///
/// Each proof covers both numbers, so one recorded from an earlier conversation proves nothing, and the two are
/// made differently, so neither end's proof can be handed back to it as the other's.
///
/// After that every message is a record, sealed for its direction (`Seal`): ChaCha20 with a key made from the
/// remote key and both numbers, then the first 16 bytes of an HMAC over the record's place in line and the
/// ciphertext. A record that was changed, replayed, dropped or reordered doesn't open, and the line ends.
///
/// What this is not: there is no forward secrecy. Someone who recorded the traffic and later got hold of the remote
/// key could read it. The key is 24 random bytes built into both apps and never leaves the family's machines.
enum Wire {
    static let magic = Array("WR1".utf8)
    static let nonceSize = 16
    static let tagSize = 16
    static let helloSize = 4 + nonceSize
    static let welcomeSize = 4 + nonceSize + 32
    static let confirmSize = 4 + 32
    /// The longest message either end takes: far more than a state or a list of episodes, far less than would hurt.
    static let longest = 4 << 20

    private static func proof(_ who: String, key: [UInt8], _ clientNonce: [UInt8], _ serverNonce: [UInt8]) -> [UInt8] {
        return HMAC.sha256(key: key, Array("WR1 \(who)".utf8) + clientNonce + serverNonce)
    }

    private static func greeting(_ bytes: [UInt8], _ kind: UInt8, _ size: Int) -> Bool {
        return bytes.count == size && Array(bytes[0..<3]) == magic && bytes[3] == kind
    }

    // MARK: The greetings

    /// The phone's first word: its random number.
    static func hello(_ clientNonce: [UInt8]) -> [UInt8] { return magic + [1] + clientNonce }

    /// The phone's number from its first word; nil when that isn't one.
    static func readHello(_ bytes: [UInt8]) -> [UInt8]? {
        return greeting(bytes, 1, helloSize) ? Array(bytes[4...]) : nil
    }

    /// The Mac Pro's answer: its own number and its proof that it has the key.
    static func welcome(key: [UInt8], clientNonce: [UInt8], serverNonce: [UInt8]) -> [UInt8] {
        return magic + [2] + serverNonce + proof("server", key: key, clientNonce, serverNonce)
    }

    /// The Mac Pro's number, when its answer proves it has the key; nil otherwise.
    static func readWelcome(_ bytes: [UInt8], key: [UInt8], clientNonce: [UInt8]) -> [UInt8]? {
        guard greeting(bytes, 2, welcomeSize) else { return nil }
        let serverNonce = Array(bytes[4..<(4 + nonceSize)])
        let given = Array(bytes[(4 + nonceSize)...])
        return same(given, proof("server", key: key, clientNonce, serverNonce)) ? serverNonce : nil
    }

    /// The phone's proof that it has the key.
    static func confirm(key: [UInt8], clientNonce: [UInt8], serverNonce: [UInt8]) -> [UInt8] {
        return magic + [3] + proof("client", key: key, clientNonce, serverNonce)
    }

    /// Whether the phone's proof holds.
    static func readConfirm(_ bytes: [UInt8], key: [UInt8], clientNonce: [UInt8], serverNonce: [UInt8]) -> Bool {
        guard greeting(bytes, 3, confirmSize) else { return false }
        return same(Array(bytes[4...]), proof("client", key: key, clientNonce, serverNonce))
    }

    // MARK: The records

    /// The two directions of one conversation. Each end seals with one and opens with the other.
    static func seals(key: [UInt8], clientNonce: [UInt8], serverNonce: [UInt8]) -> (toServer: Seal, toClient: Seal) {
        func made(_ direction: String, _ use: String) -> [UInt8] {
            return HMAC.sha256(key: key, Array("WR1 key \(direction) \(use)".utf8) + clientNonce + serverNonce)
        }
        return (Seal(hide: made("c2s", "enc"), sign: made("c2s", "mac")), Seal(hide: made("s2c", "enc"), sign: made("s2c", "mac")))
    }

    /// One direction of a conversation: seals each message in turn at one end, opens each in turn at the other.
    /// Both count the records, and the count goes into each record's cipher and its tag: that's what makes a
    /// record sent twice, or out of its turn, fail to open. A Seal is for one thread at a time.
    struct Seal {
        private let hide: [UInt8]
        private let sign: [UInt8]
        private var turn: UInt64 = 0

        fileprivate init(hide: [UInt8], sign: [UInt8]) {
            self.hide = hide
            self.sign = sign
        }

        private func bytes(_ n: UInt64, bigEndian: Bool) -> [UInt8] {
            let shifts = bigEndian ? Array(stride(from: 56, through: 0, by: -8)) : Array(stride(from: 0, through: 56, by: 8))
            return shifts.map { UInt8(truncatingIfNeeded: n >> UInt64($0)) }
        }

        private func tag(_ hidden: [UInt8]) -> [UInt8] {
            return Array(HMAC.sha256(key: sign, bytes(turn, bigEndian: true) + hidden)[0..<Wire.tagSize])
        }

        private func cipher(_ data: [UInt8]) -> [UInt8] {
            return ChaCha20.xor(key: hide, nonce: [0, 0, 0, 0] + bytes(turn, bigEndian: false), data)
        }

        /// The next record: [message] hidden, then its tag.
        mutating func seal(_ message: [UInt8]) -> [UInt8] {
            let hidden = cipher(message)
            let record = hidden + tag(hidden)
            turn += 1
            return record
        }

        /// The message in the next record; nil when it isn't the record expected next, exactly as sealed. After a
        /// nil the line can't be trusted and must be ended.
        mutating func open(_ record: [UInt8]) -> [UInt8]? {
            guard record.count >= Wire.tagSize else { return nil }
            let hidden = Array(record[0..<(record.count - Wire.tagSize)])
            guard same(Array(record[(record.count - Wire.tagSize)...]), tag(hidden)) else { return nil }
            let message = cipher(hidden)
            turn += 1
            return message
        }
    }
}
