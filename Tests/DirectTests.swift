import Foundation

// The direct line between the phone and the Mac Pro (Shared/Socket.swift, Link.swift, Direct.swift), over real
// connections on this machine: the Mac Pro's end (DirectServer) and the phone's (DirectClient) talking to each
// other, and each of them faced with an other end that is silent, gone, or hasn't the key.

private let key = Array("0123456789abcdef0123456789abcdef0123456789abcdef".utf8)
private let otherKey = Array("ffffffffffffffffffffffffffffffffffffffffffffffff".utf8)

/// A Mac Pro's end that keeps what it's asked, with times short enough to test with.
private final class Mac {
    let server: DirectServer
    let asked = Box<[[String: Any]]>([])
    let phones = Box<[Int]>([])
    var port: UInt16 = 0

    init(key k: [UInt8] = key, limit: Int = 8, port p: UInt16 = 0) {
        server = DirectServer(key: k, limit: limit)
        server.times.silence = 0.5
        server.times.greeting = 0.5
        server.greeting = { ["state": ["playing": false]] }
        server.onPhones = { [phones] n in phones.change { $0.append(n) } }
        server.onCommand = { [asked] c, answer in
            asked.change { $0.append(c) }
            if c["op"] as? String == "episodes" { answer(["reply": c["reply"] ?? "", "data": ["one", "two"]]) }
        }
        port = server.start(port: p) ?? 0
    }
}

/// A phone's end that keeps what it's told.
private final class Phone {
    let client: DirectClient
    let told = Box<[[String: Any]]>([])
    let line = Box<[Bool]>([])

    init(port: UInt16, key k: [UInt8] = key, hosts: [String] = ["127.0.0.1"], stagger: Double = 0.05) {
        client = DirectClient(key: k)
        client.times.connect = 0.5
        client.times.greeting = 0.5
        client.times.stagger = stagger
        client.times.ping = 0.05
        client.times.silence = 0.5
        client.times.retry = [0.05, 0.1]
        client.onMessage = { [told] m in told.change { $0.append(m) } }
        client.onLine = { [line] up in line.change { $0.append(up) } }
        client.aim(hosts, port: port)
        client.start()
    }

    var up: Bool { return client.up }
}

func directTests() {
    test("Direct: the phone's commands reach the Mac Pro, in order") {
        let mac = Mac(), phone = Phone(port: mac.port)
        check(mac.port != 0, "listening")
        check(wait(2) { phone.up }, "the line came up")
        for i in 0..<300 { check(phone.client.send(["op": "key", "key": "k\(i)"]), "sent \(i)") }
        check(wait(2) { mac.asked.value.count == 300 }, "all arrived: \(mac.asked.value.count)")
        equal(mac.asked.value.compactMap { $0["key"] as? String }, (0..<300).map { "k\($0)" })
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: a batch comes through as its commands") {
        let mac = Mac(), phone = Phone(port: mac.port)
        check(wait(2) { phone.up })
        _ = phone.client.send(["batch": [["op": "move", "dx": 3, "dy": 1], ["op": "click"]]])
        check(wait(2) { mac.asked.value.count == 2 })
        equal(mac.asked.value.compactMap { $0["op"] as? String }, ["move", "click"])
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: the phone is given the Mac Pro's state the moment it's let in") {
        let mac = Mac(), phone = Phone(port: mac.port)
        check(wait(2) { !phone.told.value.isEmpty })
        check((phone.told.value.first?["state"] as? [String: Any])?["playing"] as? Bool == false)
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: what the Mac Pro says reaches every phone, and an answer only the one that asked") {
        let mac = Mac(), a = Phone(port: mac.port), b = Phone(port: mac.port)
        check(wait(2) { a.up && b.up && mac.server.phones == 2 })
        mac.server.tell(["state": ["locked": true]])
        func locked(_ p: Phone) -> Bool {
            return p.told.value.contains { ($0["state"] as? [String: Any])?["locked"] as? Bool == true }
        }
        check(wait(2) { locked(a) && locked(b) }, "both told")
        _ = a.client.send(["op": "episodes", "reply": "r1"])
        check(wait(2) { a.told.value.contains { $0["reply"] as? String == "r1" } }, "the one that asked is answered")
        Thread.sleep(forTimeInterval: 0.1)
        check(!b.told.value.contains { $0["reply"] != nil }, "the other isn't")
        a.client.stop(); b.client.stop(); mac.server.stop()
    }

    test("Direct: the phone times the line") {
        let mac = Mac(), phone = Phone(port: mac.port)
        check(wait(2) { phone.client.delay != nil }, "a ping came back")
        check((phone.client.delay ?? 9) < 0.5, "and quickly, on one machine")
        check(mac.asked.value.isEmpty, "pings aren't commands")
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: a phone without the key is not let in") {
        let mac = Mac(), phone = Phone(port: mac.port, key: otherKey)
        Thread.sleep(forTimeInterval: 0.5)
        check(!phone.up)
        check(!phone.client.send(["op": "click"]), "nothing can be sent")
        equal(mac.server.phones, 0)
        check(mac.asked.value.isEmpty)
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: the phone won't talk to a Mac that hasn't the key") {
        let mac = Mac(key: otherKey), phone = Phone(port: mac.port)
        Thread.sleep(forTimeInterval: 0.5)
        check(!phone.up)
        check(phone.told.value.isEmpty, "nothing it says is listened to")
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: noise on the port doesn't trouble the Mac Pro") {
        let mac = Mac()
        for junk in [randomBytes(300), [0, 0, 0, 20] + Array("WR9".utf8) + randomBytes(17), [0xff, 0xff, 0xff, 0xff], []] {
            guard let s = Socket.connect("127.0.0.1", mac.port, timeout: 1) else { check(false, "connected"); continue }
            _ = s.write(junk)
            Thread.sleep(forTimeInterval: 0.05)
            s.close()
        }
        let phone = Phone(port: mac.port)
        check(wait(2) { phone.up }, "a real phone still gets in")
        equal(mac.server.phones, 1)
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: the phone knows within moments when the Mac Pro stops answering") {
        // A Mac that greets properly and then says nothing more, its connection left open: asleep, or off the network.
        guard let listener = Socket.listen(0) else { check(false, "listening"); return }
        let held = Box<[Link]>([])
        Thread.detachNewThread {
            while let s = listener.accept(timeout: 3) {
                if let l = Link.asMac(s, key: key, timeout: 1) { held.change { $0.append(l) } }
            }
        }
        let phone = Phone(port: listener.port)
        check(wait(2) { phone.up }, "up at first")
        let start = Date()
        check(wait(3) { !phone.up }, "then known to be gone")
        check(Date().timeIntervalSince(start) < 1.5, "within its patience (0.5 s here)")
        check(!phone.client.send(["op": "click"]), "and nothing more is sent into it")
        phone.client.stop(); listener.close()
    }

    test("Direct: the Mac Pro lets go of a phone that goes silent") {
        let mac = Mac()
        guard let s = Socket.connect("127.0.0.1", mac.port, timeout: 1), let link = Link.asPhone(s, key: key, timeout: 1) else {
            check(false, "connected"); return
        }
        check(wait(2) { mac.server.phones == 1 }, "let in")
        check(wait(3) { mac.server.phones == 0 }, "let go")
        // Word of it comes on a queue of its own, a moment after.
        check(wait(2) { mac.phones.value == [1, 0] }, "said so, in order: \(mac.phones.value)")
        link.close(); mac.server.stop()
    }

    test("Direct: the phone finds the Mac Pro again when it's back") {
        let first = Mac()
        let port = first.port
        let phone = Phone(port: port)
        check(wait(2) { phone.up })
        first.server.stop()
        check(wait(3) { !phone.up }, "gone")
        var second: Mac?
        check(wait(3) { second = Mac(port: port); return second?.port == port }, "back on the same port")
        check(wait(3) { phone.up }, "found again")
        _ = phone.client.send(["op": "toggle"])
        check(wait(2) { second?.asked.value.count == 1 }, "and listening")
        equal(phone.line.value, [true, false, true])
        phone.client.stop(); second?.server.stop()
    }

    test("Direct: told to hurry, the phone tries again now, not after its pause") {
        // Something that isn't the Mac Pro answers first, so the phone's first try is known to have failed.
        var other: Socket? = Socket.listen(0)
        let port = other?.port ?? 0
        let client = DirectClient(key: key)
        client.times.connect = 0.5
        client.times.greeting = 0.5
        client.times.retry = [30]
        client.aim(["127.0.0.1"], port: port)
        client.start()
        guard let stranger = other?.accept(timeout: 2) else { check(false, "the phone's first try"); client.stop(); return }
        stranger.close()
        other = nil
        var mac: Mac?
        check(wait(3) { mac = Mac(port: port); return mac?.port == port }, "the Mac Pro is there now")
        check(!wait(0.4) { client.up }, "the phone is still pausing")
        client.hurry()
        check(wait(2) { client.up }, "and tries at once when hurried")
        client.stop(); mac?.server.stop()
    }

    test("Direct: told the network changed under it, the phone makes the line again at once") {
        let mac = Mac()
        let client = DirectClient(key: key)
        let line = Box<[Bool]>([])
        client.times.retry = [30]
        client.onLine = { up in line.change { $0.append(up) } }
        client.aim(["127.0.0.1"], port: mac.port)
        client.start()
        check(wait(2) { client.up }, "up")
        client.again()
        check(wait(1) { line.value == [true, false, true] }, "ended and made again, not after its pause: \(line.value)")
        check(wait(2) { mac.server.phones == 1 }, "the Mac Pro has the new line and has let the old one go")
        client.stop(); mac.server.stop()
    }

    test("Direct: the phone tries each address it was given") {
        let mac = Mac(), phone = Phone(port: mac.port, hosts: ["127.0.0.2", "no such host.invalid", "127.0.0.1"])
        check(wait(4) { phone.up })
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: an address that's slow to answer doesn't hold the others up") {
        let mac = Mac()
        let client = DirectClient(key: key)
        client.times.stagger = 0.05
        // The first address is one that takes its time to come to nothing (a card of the Mac Pro's the phone can't
        // reach, a name that's slow to look up).
        client.dial = { host, port, timeout in
            if host == "slow" { Thread.sleep(forTimeInterval: 1.5); return nil }
            return Socket.connect(host, port, timeout: timeout)
        }
        client.aim(["slow", "127.0.0.1"], port: mac.port)
        client.start()
        check(wait(0.75) { client.up }, "the line is up while the first address is still being waited for")
        client.stop(); mac.server.stop()
    }

    test("Direct: two addresses that both answer make one line") {
        // Both called at the same moment, so that both answer.
        let mac = Mac(), phone = Phone(port: mac.port, hosts: ["127.0.0.1", "localhost"], stagger: 0)
        check(wait(2) { phone.up })
        check(wait(2) { mac.server.phones == 1 })
        Thread.sleep(forTimeInterval: 0.3)
        equal(mac.server.phones, 1, "the one that came second was closed; the Mac Pro has the one phone:")
        equal(phone.line.value, [true], "and the phone the one line:")
        _ = phone.client.send(["op": "click"])
        check(wait(2) { mac.asked.value.count == 1 }, "which is the one that works")
        phone.client.stop(); mac.server.stop()
    }

    test("Direct: when nothing answers at all, the next round of tries follows at once") {
        let calls = Box(0)
        let client = DirectClient(key: key)
        client.times.retry = [0.5]
        // An address that answers nothing: each call to it takes its whole time.
        client.dial = { _, _, _ in
            calls.change { $0 += 1 }
            Thread.sleep(forTimeInterval: 0.4)
            return nil
        }
        client.aim(["nobody"], port: 9)
        client.start()
        Thread.sleep(forTimeInterval: 1.25)
        client.stop()
        equal(calls.value, 3, "tries half a second apart, the time each took counted in:")
    }

    test("Direct: an address still being called isn't called again meanwhile") {
        let slow = Box(0)
        let client = DirectClient(key: key)
        client.times.connect = 0.05
        client.times.greeting = 0.05
        client.times.stagger = 0.01
        client.times.retry = [0.05]
        // A name that takes longer to look up than a whole round of tries lasts.
        client.dial = { host, _, _ in
            if host == "slow" {
                slow.change { $0 += 1 }
                Thread.sleep(forTimeInterval: 0.9)
            }
            return nil
        }
        client.aim(["quick", "slow"], port: 9)
        client.start()
        Thread.sleep(forTimeInterval: 0.7)
        client.stop()
        equal(slow.value, 1, "called once, however many rounds pass meanwhile:")
    }

    test("Direct: the phone can be pointed somewhere else") {
        let mac = Mac(), phone = Phone(port: 1, hosts: [])
        Thread.sleep(forTimeInterval: 0.2)
        check(!phone.up)
        phone.client.aim(["127.0.0.1"], port: mac.port)
        check(wait(2) { phone.up })
        phone.client.stop()
        check(wait(2) { !phone.up && mac.server.phones == 0 }, "stopped: the line is closed at both ends")
        mac.server.stop()
    }

    test("Direct: more phones than the Mac Pro allows are turned away") {
        let mac = Mac(limit: 2)
        let phones = (0..<3).map { _ in Phone(port: mac.port) }
        check(wait(2) { phones.filter { $0.up }.count == 2 }, "two in")
        Thread.sleep(forTimeInterval: 0.3)
        equal(phones.filter { $0.up }.count, 2, "the third stays out:")
        equal(mac.server.phones, 2)
        phones.forEach { $0.client.stop() }
        mac.server.stop()
    }

    test("Link: a long message arrives whole, and one too long is refused before it's sent") {
        guard let listener = Socket.listen(0) else { check(false, "listening"); return }
        let got = Box<[Int]>([])
        Thread.detachNewThread {
            guard let s = listener.accept(timeout: 3), let l = Link.asMac(s, key: key, timeout: 1) else { return }
            while true {
                switch l.next(timeout: 2) {
                case .message(let m): got.change { $0.append(m.count) }
                case .nothing, .ended: return
                }
            }
        }
        guard let s = Socket.connect("127.0.0.1", listener.port, timeout: 1), let link = Link.asPhone(s, key: key, timeout: 1) else {
            check(false, "connected"); return
        }
        check(link.send([UInt8](repeating: 7, count: 300_000)))
        check(!link.send([UInt8](repeating: 7, count: Wire.longest + 1)), "too long")
        check(link.send([1, 2, 3]), "the line is still good after a refusal")
        check(wait(3) { got.value == [300_000, 3] }, "got \(got.value)")
        link.close(); listener.close()
    }
}
