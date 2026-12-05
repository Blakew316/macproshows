import Foundation

// The direct line's protocol (Shared/Wire.swift), without any network: the three greetings by which each end proves
// it has the remote key, and the sealed records that follow. The exact bytes are pinned against a second
// implementation (Python: hmac, and ChaCha20 from the "cryptography" package), so the Mac Pro's app and the
// phone's, built at different times, can't drift apart unnoticed.

private let key = Array("0123456789abcdef0123456789abcdef0123456789abcdef".utf8)
private let clientNonce: [UInt8] = (0..<16).map { UInt8($0) }
private let serverNonce: [UInt8] = (100..<116).map { UInt8($0) }

private func pair() -> (toServer: Wire.Seal, atServer: Wire.Seal, toClient: Wire.Seal, atClient: Wire.Seal) {
    let a = Wire.seals(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
    let b = Wire.seals(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
    return (a.toServer, b.toServer, a.toClient, b.toClient)
}

func wireTests() {
    test("Wire: the greetings are the bytes the protocol says") {
        equal(hex(Wire.hello(clientNonce)), "57523101" + hex(clientNonce))
        equal(hex(Wire.welcome(key: key, clientNonce: clientNonce, serverNonce: serverNonce)),
              "575231026465666768696a6b6c6d6e6f707172736b3ae4a1e2ab3d03a56a3d121a39fd3360aa93b2494f2a4a361595302c867576")
        equal(hex(Wire.confirm(key: key, clientNonce: clientNonce, serverNonce: serverNonce)),
              "57523103c5f399c57d0ff356dae9865bdefc2357c9957bb739894ba202a3c0dbd2daecdb")
        equal(Wire.helloSize, 20); equal(Wire.welcomeSize, 52); equal(Wire.confirmSize, 36)
    }

    test("Wire: each end accepts the other's greeting when both have the key") {
        equal(Wire.readHello(Wire.hello(clientNonce)) ?? [], clientNonce)
        let welcome = Wire.welcome(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
        equal(Wire.readWelcome(welcome, key: key, clientNonce: clientNonce) ?? [], serverNonce)
        let confirm = Wire.confirm(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
        check(Wire.readConfirm(confirm, key: key, clientNonce: clientNonce, serverNonce: serverNonce))
    }

    test("Wire: a Mac Pro without the key is not believed") {
        let other = Array("another key entirely, of the same sort of length".utf8)
        let welcome = Wire.welcome(key: other, clientNonce: clientNonce, serverNonce: serverNonce)
        check(Wire.readWelcome(welcome, key: key, clientNonce: clientNonce) == nil)
    }

    test("Wire: a phone without the key is not let in") {
        let other = Array("another key entirely, of the same sort of length".utf8)
        let confirm = Wire.confirm(key: other, clientNonce: clientNonce, serverNonce: serverNonce)
        check(!Wire.readConfirm(confirm, key: key, clientNonce: clientNonce, serverNonce: serverNonce))
    }

    test("Wire: a greeting recorded from another conversation is refused") {
        // The Mac Pro's proof for one phone's number doesn't pass for another's, nor a phone's for another Mac number.
        let welcome = Wire.welcome(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
        check(Wire.readWelcome(welcome, key: key, clientNonce: serverNonce) == nil)
        let confirm = Wire.confirm(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
        check(!Wire.readConfirm(confirm, key: key, clientNonce: clientNonce, serverNonce: clientNonce))
        // And the Mac Pro's proof can't be handed back to it as a phone's (the two are made differently).
        let proof = Array(welcome[20...])
        check(!Wire.readConfirm(Wire.magic + [3] + proof, key: key, clientNonce: clientNonce, serverNonce: serverNonce))
    }

    test("Wire: greetings of the wrong shape are refused") {
        check(Wire.readHello([]) == nil)
        check(Wire.readHello(Array("WR2".utf8) + [1] + clientNonce) == nil)
        check(Wire.readHello(Wire.magic + [2] + clientNonce) == nil)
        check(Wire.readHello(Wire.hello(clientNonce) + [0]) == nil)
        check(Wire.readWelcome([1, 2, 3], key: key, clientNonce: clientNonce) == nil)
        check(!Wire.readConfirm([], key: key, clientNonce: clientNonce, serverNonce: serverNonce))
    }

    test("Wire: sealed records are the bytes the protocol says") {
        var s = Wire.seals(key: key, clientNonce: clientNonce, serverNonce: serverNonce)
        let move = Array("{\"op\":\"move\",\"dx\":3,\"dy\":-1}".utf8)
        equal(hex(s.toServer.seal(move)), "f25c430e6b0010fb0c08a85c18024bb744900998dcedbd165a8490f8bc49a85ae74c74c61d74ead9a040d747")
        equal(hex(s.toServer.seal(move)), "ba64e67a05e477835ce831e8ad44395b545027bd9b52a92c5b716719de68ed677ae396b9fae6d5486134cda1")
        equal(hex(s.toClient.seal(Array("{\"pong\":1}".utf8))), "3aa33c463d6300b3db4a6fa3dc80d307f1c2b13277cad7b4cee1")
    }

    test("Wire: what one end seals the other opens, in order") {
        var p = pair()
        for message in [Array("first".utf8), [], randomBytes(70_000), Array("last".utf8)] {
            let record = p.toServer.seal(message)
            equal(record.count, message.count + Wire.tagSize)
            equal(p.atServer.open(record) ?? [0xee], message)
        }
        let back = p.toClient.seal(Array("and back".utf8))
        equal(p.atClient.open(back) ?? [], Array("and back".utf8))
    }

    test("Wire: a record changed anywhere is refused") {
        let message = Array("click".utf8)
        for i in 0..<(message.count + Wire.tagSize) {
            var p = pair()
            var record = p.toServer.seal(message)
            record[i] ^= 0x01
            check(p.atServer.open(record) == nil, "byte \(i) changed")
        }
        var p = pair()
        let record = p.toServer.seal(message)
        check(p.atServer.open(Array(record.dropLast())) == nil, "cut short")
        check(p.atServer.open([]) == nil, "empty")
    }

    test("Wire: a record sent again, or out of its turn, is refused") {
        var p = pair()
        let first = p.toServer.seal(Array("one".utf8)), second = p.toServer.seal(Array("two".utf8))
        check(p.atServer.open(second) == nil, "the second before the first")
        equal(p.atServer.open(first) ?? [], Array("one".utf8))
        check(p.atServer.open(first) == nil, "the first again")
        equal(p.atServer.open(second) ?? [], Array("two".utf8))
    }

    test("Wire: a record doesn't open going the other way, or in another conversation") {
        var p = pair()
        let record = p.toServer.seal(Array("mine".utf8))
        check(p.atClient.open(record) == nil, "handed back to the phone")
        var other = Wire.seals(key: key, clientNonce: serverNonce, serverNonce: clientNonce)
        check(other.toServer.open(record) == nil, "another conversation")
        var wrong = Wire.seals(key: Array("some other key".utf8), clientNonce: clientNonce, serverNonce: serverNonce)
        check(wrong.toServer.open(record) == nil, "another key")
    }
}
