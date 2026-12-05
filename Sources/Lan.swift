import Foundation

/// The Mac Pro's place on the home network, read from what macOS's own tools print: its network cards in use
/// (`/sbin/ifconfig`), and whether it wakes when the network calls it (`pmset -g`). The phone is told both
/// (Remote.swift): the addresses are where it finds this Mac directly at home, and the cards' hardware addresses
/// are what the Mac Studio wakes it with while it sleeps (relay/wol.py).
///
/// Only the reading is here, so that nothing needs a Mac: Tests/LanTests.swift runs anywhere. Power.swift runs the
/// tools.
enum Lan {
    /// A network card in use: its name ("en0"), its hardware address (lower case, colons), its address and its
    /// network's broadcast address.
    struct Card: Equatable {
        var name: String
        var mac: String
        var ip: String
        var bcast: String

        /// As the meeting point takes it (the "lan" in the Mac Pro's state).
        var said: [String: String] { return ["mac": mac, "ip": ip, "bcast": bcast] }
    }

    /// The cards in [text] (ifconfig's account of every interface) that are on a network: a hardware address, an
    /// address with a broadcast address, and not said to be inactive. Tunnels (Tailscale's), the loopback and a
    /// card that gave itself an address (169.254...) aren't.
    static func cards(ifconfig text: String) -> [Card] {
        var found = [Card]()
        var card = Card(name: "", mac: "", ip: "", bcast: "")
        var active = true
        func finish() {
            let own = card.ip.hasPrefix("169.254.") || card.ip.hasPrefix("127.")
            if active, !own, hardware(card.mac), address(card.ip), address(card.bcast) { found.append(card) }
            card = Card(name: "", mac: "", ip: "", bcast: "")
            active = true
        }
        for line in text.split(separator: "\n") {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = words.first else { continue }
            if line.first != " ", line.first != "\t" {
                // An interface's own line ("en0: flags=..."): the one before it is complete.
                finish()
                card.name = first.hasSuffix(":") ? String(first.dropLast()) : first
            } else if first == "ether", words.count > 1 {
                card.mac = words[1].lowercased()
            } else if first == "inet", words.count > 1, card.ip.isEmpty {
                card.ip = words[1]
                if let at = words.firstIndex(of: "broadcast"), at + 1 < words.count { card.bcast = words[at + 1] }
            } else if first == "status:", words.count > 1 {
                active = words[1] == "active"
            }
        }
        finish()
        return found
    }

    /// Whether [text] (`pmset -g`'s settings) says the Mac wakes for the network ("womp 1"); nil when it doesn't
    /// say.
    static func wakes(pmset text: String) -> Bool? {
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            if words.count >= 2, words[0] == "womp" { return words[1] == "1" }
        }
        return nil
    }

    /// Where a phone at home can find this Mac: each card's address, then the Mac's name on the home network
    /// (which still finds it after the router gives it another address). [name] counts only when it's such a
    /// name ("Mac-Pro.local").
    static func hosts(_ cards: [Card], name: String?) -> [String] {
        var all = cards.map { $0.ip }
        if let name = name, name.hasSuffix(".local"), !name.contains(" ") { all.append(name) }
        var seen = Set<String>()
        return all.filter { seen.insert($0).inserted }
    }

    /// Whether [text] is a hardware address: six pairs of hex digits with colons between.
    private static func hardware(_ text: String) -> Bool {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 6 && parts.allSatisfy { $0.count == 2 && UInt8($0, radix: 16) != nil }
    }

    /// Whether [text] is an IPv4 address: four numbers up to 255 with dots between.
    private static func address(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}
