"""Wake-on-LAN for the Mac Pro, sent by the meeting point (remote.py) when the phone asks (POST /phone/wake).

A sleeping Mac Pro can't be reached through the internet, but the Mac Studio is on the same home network and can send
it the "magic packet" a network card listens for in its sleep: six bytes of ff, then the card's hardware address
sixteen times, to the network's broadcast address. The Mac Pro says what its cards and their networks are while it's
awake (the "lan" in its state: [{"mac": "a8:20:66:01:02:03", "bcast": "192.168.68.255", "ip": "192.168.68.77"}]).

`clean` keeps only what's safe to act on: real hardware addresses, and addresses on a home network. So nothing is
ever sent out to the internet, whatever a state says.

The Mac Pro wakes for it only when "Wake for network access" is on in its Energy Saver settings; Ethernet is the
dependable way in.
"""
import ipaddress
import re
import socket

# Where a packet may go: the private ranges a home network uses, a link-local address, this machine itself.
HOME = [ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "127.0.0.0/8")]
MAC = re.compile(r"^[0-9a-f]{2}([:-][0-9a-f]{2}){5}$")
CARDS = 8     # no Mac has more network cards than this; a longer list isn't the Mac Pro's
TIMES = 3     # a lone datagram can be lost, so each goes this many times


def hardware(text):
    """The six bytes of a hardware address written as "a8:20:66:01:02:03" (or with dashes); None when [text] isn't
    one, or is all zeros or all ones (what a tunnel or a broadcast has, never a card)."""
    if not isinstance(text, str) or not MAC.match(text.strip().lower()):
        return None
    raw = bytes.fromhex(re.sub("[:-]", "", text.strip().lower()))
    return None if raw in (b"\x00" * 6, b"\xff" * 6) else raw


def at_home(text):
    """Whether [text] is an IPv4 address on a home network (see HOME)."""
    if not isinstance(text, str):
        return False
    try:
        address = ipaddress.IPv4Address(text.strip())
    except ValueError:
        return False
    return any(address in network for network in HOME)


def clean(lan):
    """What of the Mac Pro's account of its network can be acted on, in the same shape: each card with its hardware
    address (lower case, colons) and whichever of "bcast" and "ip" are at home. A card with neither is left out, as
    is anything that isn't a card. Cleaning what's already clean changes nothing, so it's also how a kept copy is
    read back."""
    cards = []
    for card in (lan if isinstance(lan, list) else [])[:CARDS]:
        if not isinstance(card, dict) or hardware(card.get("mac")) is None:
            continue
        kept = {"mac": card["mac"].strip().lower().replace("-", ":")}
        for where in ("bcast", "ip"):
            if at_home(card.get(where)):
                kept[where] = card[where].strip()
        if len(kept) > 1:
            cards.append(kept)
    return cards


def packet(mac):
    """The magic packet for a card's six-byte hardware address."""
    return b"\xff" * 6 + mac * 16


def wake(cards, port=9):
    """Sends each card's magic packet to its network's broadcast address and to the address it last had, TIMES
    times each. [cards] must have been through `clean`. Returns how many datagrams went out; 0 means nothing is
    known of the Mac Pro's network (or the network refused every one)."""
    sent = 0
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for card in cards:
            data = packet(hardware(card["mac"]))
            for where in ("bcast", "ip"):
                if where not in card:
                    continue
                for _ in range(TIMES):
                    try:
                        s.sendto(data, (card[where], port))
                        sent += 1
                    except OSError:
                        pass
    return sent
