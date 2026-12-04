import Foundation

// The Mac Pro's place on the home network, read from what macOS's own tools print (Sources/Lan.swift).

/// What /sbin/ifconfig prints on a Mac Pro with its Ethernet in use, its Wi-Fi off and Tailscale running.
private let macPro = """
lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384
\toptions=1203<RXCSUM,TXCSUM,TXSTATUS,SW_TIMESTAMP>
\tinet 127.0.0.1 netmask 0xff000000
\tinet6 ::1 prefixlen 128
\tinet6 fe80::1%lo0 prefixlen 64 scopeid 0x1
\tnd6 options=201<PERFORMNUD,DAD>
gif0: flags=8010<POINTOPOINT,MULTICAST> mtu 1280
stf0: flags=0<> mtu 1280
en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\toptions=10b<RXCSUM,TXCSUM,VLAN_HWTAGGING,AV>
\tether A8:20:66:01:02:03
\tinet6 fe80::1c3e:7a2b:11aa:22bb%en0 prefixlen 64 secured scopeid 0x4
\tinet 192.168.68.77 netmask 0xffffff00 broadcast 192.168.68.255
\tnd6 options=201<PERFORMNUD,DAD>
\tmedia: autoselect (1000baseT <full-duplex,flow-control>)
\tstatus: active
en1: flags=8823<UP,BROADCAST,SMART,SIMPLEX,MULTICAST> mtu 1500
\tether 00:3e:e1:c4:5d:6e
\tmedia: autoselect (<unknown type>)
\tstatus: inactive
bridge0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\toptions=63<RXCSUM,TXCSUM,TSO4,TSO6>
\tether 02:3e:e1:00:11:22
\tConfiguration:
\t\tid 0:0:0:0:0:0 priority 0 hellotime 0 fwddelay 0
\tmedia: <unknown type>
\tstatus: inactive
utun0: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1280
\tinet 100.101.102.103 --> 100.101.102.103 netmask 0xffffffff
\tinet6 fe80::aa20:66ff:fe01:203%utun0 prefixlen 64 scopeid 0xa
"""

func lanTests() {
    let en0 = Lan.Card(name: "en0", mac: "a8:20:66:01:02:03", ip: "192.168.68.77", bcast: "192.168.68.255")

    test("Lan: the cards with an address on a network") {
        equal(Lan.cards(ifconfig: macPro), [en0])
    }

    test("Lan: two cards in use are both told, in ifconfig's order") {
        // (Its Wi-Fi turned on: the lines only en1 has, for the ones a card in use has.)
        let wifi = macPro.replacingOccurrences(of: "\tmedia: autoselect (<unknown type>)\n\tstatus: inactive",
                                               with: "\tinet 192.168.68.91 netmask 0xffffff00 broadcast 192.168.68.255\n\tstatus: active")
        check(wifi != macPro, "the Wi-Fi was turned on")
        equal(Lan.cards(ifconfig: wifi), [en0, Lan.Card(name: "en1", mac: "00:3e:e1:c4:5d:6e", ip: "192.168.68.91", bcast: "192.168.68.255")])
    }

    test("Lan: a card with its cable out, or an address it gave itself, isn't on a network") {
        let unplugged = macPro.replacingOccurrences(of: "status: active", with: "status: inactive")
        equal(Lan.cards(ifconfig: unplugged), [])
        let alone = macPro.replacingOccurrences(of: "inet 192.168.68.77 netmask 0xffffff00 broadcast 192.168.68.255",
                                                with: "inet 169.254.12.34 netmask 0xffff0000 broadcast 169.254.255.255")
        equal(Lan.cards(ifconfig: alone), [])
    }

    test("Lan: what isn't ifconfig's account is no cards") {
        equal(Lan.cards(ifconfig: ""), [])
        equal(Lan.cards(ifconfig: "garbage\n\tinet\n\tether\n"), [])
        equal(Lan.cards(ifconfig: "en0: flags=1<UP>\n\tether not:a:mac\n\tinet 1.2.3 netmask 0 broadcast x\n"), [])
    }

    test("Lan: a card as the meeting point takes it") {
        equal(en0.said, ["mac": "a8:20:66:01:02:03", "ip": "192.168.68.77", "bcast": "192.168.68.255"])
    }

    test("Lan: whether the Mac wakes for the network") {
        let on = "System-wide power settings:\nCurrently in use:\n standby              1\n womp                 1\n sleep                10\n"
        equal(Lan.wakes(pmset: on), true)
        equal(Lan.wakes(pmset: on.replacingOccurrences(of: "womp                 1", with: "womp                 0")), false)
        check(Lan.wakes(pmset: " sleep 10\n") == nil, "not said")
        check(Lan.wakes(pmset: "") == nil)
    }

    test("Lan: where a phone at home can find this Mac") {
        equal(Lan.hosts([en0], name: "Mac-Pro.local"), ["192.168.68.77", "Mac-Pro.local"])
        equal(Lan.hosts([en0], name: nil), ["192.168.68.77"])
        equal(Lan.hosts([en0], name: "localhost"), ["192.168.68.77"], "only a name the home network knows:")
        equal(Lan.hosts([en0], name: "192.168.68.77"), ["192.168.68.77"])
        equal(Lan.hosts([], name: "Mac-Pro.local"), ["Mac-Pro.local"])
    }
}
