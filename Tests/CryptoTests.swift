import Foundation

// SHA-256, HMAC-SHA256 and ChaCha20 (Shared/Crypto.swift) against their published test vectors, and against values
// worked out by other implementations (Python's hashlib and hmac, and the "cryptography" package for ChaCha20) at
// the lengths where padding and block edges go wrong: a wrong digest or keystream here would not show as an error
// anywhere else, only as two ends that can't talk, or worse, a line that isn't protected.

private func pattern(_ count: Int, _ step: Int, _ first: Int) -> [UInt8] {
    return (0..<count).map { UInt8(($0 * step + first) % 256) }
}

func cryptoTests() {
    test("SHA-256 gives the published digests") {
        equal(hex(SHA256.hash([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        equal(hex(SHA256.hash(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        equal(hex(SHA256.hash(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
              "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    test("SHA-256 is right where the padding spills into another block") {
        // Bytes (i * 7 + 3) mod 256; digests from Python's hashlib.
        equal(hex(SHA256.hash(pattern(55, 7, 3))), "e7313d333c272e639f790978283f9eb392e843d0f29b7016828bb1daa4aac70b")
        equal(hex(SHA256.hash(pattern(56, 7, 3))), "4324d65f3c103567f5589c710bc08f8523f929a9272e3af36fc968e52abc6c27")
        equal(hex(SHA256.hash(pattern(64, 7, 3))), "39e3d7b6b5d075d37d053ad89b24b41bef4f3c29760c84447cab3f3be1882241")
        equal(hex(SHA256.hash(pattern(119, 7, 3))), "9ce7368e4daf32341631b492e80359dc9f594b48453cd0dd5bf0b19279cc177e")
        equal(hex(SHA256.hash(pattern(1000, 7, 3))), "1e9bc38cbf860b9ec31918b065f9b52476c549a782e0e7990bed8ce3868d2371")
    }

    test("HMAC-SHA256 gives the published tags (RFC 4231)") {
        equal(hex(HMAC.sha256(key: [UInt8](repeating: 0x0b, count: 20), Array("Hi There".utf8))),
              "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
        equal(hex(HMAC.sha256(key: Array("Jefe".utf8), Array("what do ya want for nothing?".utf8))),
              "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        equal(hex(HMAC.sha256(key: [UInt8](repeating: 0xaa, count: 131),
                              Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8))),
              "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
    }

    test("HMAC-SHA256 is right for keys shorter than, as long as, and longer than a block") {
        // Keys (i * 5 + 1) mod 256, data (i * 3 + 2) mod 256; tags from Python's hmac.
        equal(hex(HMAC.sha256(key: pattern(1, 5, 1), pattern(0, 3, 2))), "2f8738164025afdddbc18665c6e8f37de9498db7fd194873c61ee30c22192a9a")
        equal(hex(HMAC.sha256(key: pattern(64, 5, 1), pattern(1, 3, 2))), "41c5810324f01160eb7a756433a967846c694049efbe459ce24130e52761a4b8")
        equal(hex(HMAC.sha256(key: pattern(65, 5, 1), pattern(100, 3, 2))), "22ba5db225f553d56084b819f6ff7bda3419679bb7dd6a42549cb5dfd090dbd7")
        equal(hex(HMAC.sha256(key: pattern(200, 5, 1), pattern(300, 3, 2))), "cd193fb41683da2d891cf931f96cedca16b2eadaa00485728b69543c0fed8974")
    }

    test("ChaCha20 gives the published ciphertext (RFC 8439, 2.4.2)") {
        let text = Array("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let out = ChaCha20.xor(key: (0..<32).map { UInt8($0) }, nonce: hex("000000000000004a00000000"), counter: 1, text)
        equal(hex(out), "6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0bf91b65c5524733ab8f593dabcd62b357"
            + "1639d624e65152ab8f530c359f0861d807ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab77937365af90bbf74a35be6"
            + "b40b8eedf2785e42874d")
    }

    test("ChaCha20 is right at the edges of its 64-byte blocks") {
        // Keys, nonces and messages drawn at random once; ciphertexts from the "cryptography" package.
        let cases: [(String, String, String, String)] = [
            ("9690ec15260bf9d6382a0170c9fc4672d2c751fd986a2655134255a86a996169", "355f0a40a46fa981c8d9fca1", "5c", "5e"),
            ("b5b17d1326f6154c31b021ee1c441d9bfbd8bc8009550c4a54a537f86c96034f", "173dfac996209259a4df9e24",
             "a2fe0597f73cfb3386eb65f596618eebf1d72207206d8432a6beff1a02f1a139a5d4bbfe1a22cb2367ca3f767a924fe35a0db62ce05a5e7954e334c3e42e5e",
             "4e0debe0557110e8ffbe438a5cd3b148209afbe453cdea097a793d4931f5c69b3dc17039b12c993bce85d813f943be3fa58601963a3002cb914ff4ab3d70a8"),
            ("f9e9537cbd55d0f1fdb3ca27b3b67c3a045a26cb1a24445f05f79afd973974a2", "824baecda361c0c892a14db7",
             "92c18b3d207dfb6d025d324faab3c0c9199497581fbc27b559a8f8d868641190265d52bfa4ab74e15c61f8b461322d8070480b867d0357107869fde7da6fe3de",
             "c93cf1293fdcb111467c5f1bd15a4cb09c0ce4d4550d54814c44a0d08722dcfb6e541f7917391ff86c61a466f5539d327caea96c6a53cfa241717ca0835810d2"),
            ("09204430c4074881f1757a3209ab6e55564ab76ca994c9d7a64cb37d52e62e04", "06ef8a8206d9654e648472fe",
             "1673300ae94a7d4e1442728aa93e1a1e95162de2d74244090a62739256feff5769e1f85d7c193cd582442b1d042de09676b37f441ff80d0bbdffe447551208334a",
             "4d3307302cfcf94da67a79fb8a4eb737a3df8b678c0a82718bf774ce33cc45154233925f4f4f116b17b394a4f077b974aebdfeb0574973b66402296e511baa6b84"),
        ]
        for (key, nonce, plain, cipher) in cases {
            equal(hex(ChaCha20.xor(key: hex(key), nonce: hex(nonce), hex(plain))), cipher, "\(plain.count / 2) bytes:")
        }
        equal(ChaCha20.xor(key: hex(cases[0].0), nonce: hex(cases[0].1), []), [], "nothing in, nothing out:")
    }

    test("ChaCha20 run twice gives the message back") {
        let key = randomBytes(32), nonce = randomBytes(12), message = randomBytes(333)
        let hidden = ChaCha20.xor(key: key, nonce: nonce, message)
        check(hidden != message)
        equal(ChaCha20.xor(key: key, nonce: nonce, hidden), message)
    }

    test("Tags compare equal only when they are") {
        check(same([1, 2, 3], [1, 2, 3]))
        check(!same([1, 2, 3], [1, 2, 4]))
        check(!same([1, 2, 3], [1, 2]))
        check(same([], []))
    }

    test("Random bytes are the number asked for, and not the same twice") {
        equal(randomBytes(16).count, 16)
        check(randomBytes(16) != randomBytes(16))
    }
}
