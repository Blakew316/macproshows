#!/usr/bin/env python3
"""The door, asked as Apple's player asks it, with every byte it answers checked against the film.

    bytes.py <the door's host> <a folder to work in> [-v]

The player part of Tests/door (main.swift) shows a film plays; it can't show the film that arrives is the right
one. This asks the door for a film of random bytes the way the player does (a few megabytes, hang up, ask again
from there; 64 KB blocks; skips; two readers at once; the file's end) and compares what comes with the file, byte
for byte. It also reads off the stand-in's own list what Google was asked for it: each part of the film once, in
pieces, however the player asks.

<the door's host> is Tests/door's own program, started here as "<host> host <stand-in port> <film id> [notes]": it
prints the door's address ("URL ...") and what the film's own reader carries ("MARK <name> <value>"), then "HEARD
<word> ..." when Google won't send the film, and takes "tally", "shut", "letgo" and "quit" on its standard input.
Standard library only (Apple's /usr/bin/python3, 3.9).
"""
import http.client
import json
import os
import random
import subprocess
import sys
import threading
import time
import urllib.request
from urllib.parse import urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
MB = 1 << 20
SIZE = 300 * MB + 12345
PIECE = 64 * MB


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    host_path, work = sys.argv[1], sys.argv[2]
    loud = "-v" in sys.argv[3:]
    os.makedirs(work, exist_ok=True)
    film = os.path.join(work, "bytes.bin")
    if not os.path.exists(film) or os.path.getsize(film) != SIZE:
        rnd = random.Random(7)
        with open(film, "wb") as f:
            left = SIZE
            while left > 0:
                n = min(left, MB)
                f.write(rnd.randbytes(n))
                left -= n
    with open(film, "rb") as f:
        FILM = f.read()
    port_file, list_file = os.path.join(work, "bytes.port"), os.path.join(work, "bytes.jsonl")
    for p in (port_file, list_file):
        try:
            os.remove(p)
        except OSError:
            pass
    standin = subprocess.Popen([sys.executable, os.path.join(HERE, "standin.py"), port_file, list_file, "fast=" + film],
                               stderr=subprocess.DEVNULL)
    host = None
    try:
        end = time.time() + 20
        while not os.path.exists(port_file) or not open(port_file).read().strip():
            if time.time() > end:
                print("FAILED: the stand-in didn't start")
                return 1
            time.sleep(0.05)
        sport = int(open(port_file).read())
        host = subprocess.Popen([host_path, "host", str(sport), "fast"] + (["notes"] if loud else []),
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, universal_newlines=True)
        return run(FILM, sport, list_file, host, loud)
    finally:
        if host is not None:
            try:
                host.stdin.write("quit\n")
                host.stdin.flush()
            except (OSError, ValueError):
                pass
            try:
                host.wait(timeout=5)
            except subprocess.TimeoutExpired:
                host.kill()
        standin.terminate()


def run(FILM, sport, list_file, host, loud):
    heard, lines = [], []
    found = {}

    def pump():
        for line in host.stdout:
            line = line.rstrip("\n")
            if line.startswith("URL "):
                found["url"] = urlparse(line[4:])
            elif line.startswith("MARK "):
                found["mark"] = line[5:].split(" ")
            elif line.startswith("HEARD "):
                heard.append(line)
            else:
                lines.append(line)
            if loud:
                print("   door:", line[:180])

    threading.Thread(target=pump, daemon=True).start()
    end = time.time() + 20
    while not ("url" in found and "mark" in found):
        if time.time() > end or host.poll() is not None:
            print("FAILED: the door didn't open")
            return 1
        time.sleep(0.05)
    url, mark = found["url"], found["mark"]
    fails = [0]

    def check(ok, what):
        print(("  ok      " if ok else "  FAILED  ") + what, flush=True)
        if not ok:
            fails[0] += 1

    def tell(what):
        urllib.request.urlopen("http://127.0.0.1:%d/control?%s" % (sport, what), timeout=5).read()

    def say(word, want):
        host.stdin.write(word + "\n")
        host.stdin.flush()
        until = time.time() + 5
        while time.time() < until:
            for l in lines:
                if l.startswith(want):
                    lines.remove(l)
                    return l
            time.sleep(0.05)
        return ""

    def asks(phase=None):
        rows, order = {}, []
        with open(list_file) as f:
            for line in f:
                j = json.loads(line)
                if j.get("done"):
                    if j["n"] in rows:
                        rows[j["n"]]["sent"] = j["sent"]
                    continue
                rows[j["n"]] = j
                order.append(j["n"])
        return [rows[n] for n in order if phase is None or rows[n]["phase"] == phase]

    def ask(rng=None, take=None, marked=True, method="GET"):
        """(status, headers, what came): [take] bytes at most, then the line is closed, as the player closes it."""
        c = http.client.HTTPConnection(url.hostname, url.port, timeout=60)
        h = {}
        if rng:
            h["Range"] = rng
        if marked:
            h[mark[0]] = mark[1]
        c.request(method, url.path, headers=h)
        r = c.getresponse()
        body = b""
        while take is None or len(body) < take:
            d = r.read(MB if take is None else min(MB, take - len(body)))
            if not d:
                break
            body += d
        c.close()
        return r.status, dict(r.getheaders()), body

    def summary(phase):
        a = asks(phase)
        named = sum(r.get("asked", 0) for r in a)
        most = max([r.get("asked", 0) for r in a] or [0])
        print("  Google was asked %d times for %.0f MB (the most in one: %.0f MB)" % (len(a), named / MB, most / MB))
        return a, named

    print("The first two bytes, then the film in bursts, hanging up each time")
    tell("phase=bursts")
    st, h, b = ask("bytes=0-1")
    check(st == 206 and b == FILM[:2] and h.get("Content-Range") == "bytes 0-1/%d" % SIZE,
          "bytes=0-1: %s, %s" % (st, h.get("Content-Range")))
    rnd = random.Random(3)
    at, took = 0, 0
    ok = True
    for i in range(24):
        n = rnd.randint(7 * MB, 11 * MB)
        st, h, b = ask("bytes=%d-%d" % (at, SIZE - 1), take=n)
        right = (st == 206 and b == FILM[at:at + len(b)] and len(b) == min(n, SIZE - at)
                 and h.get("Content-Range") == "bytes %d-%d/%d" % (at, SIZE - 1, SIZE))
        if not right:
            ok = False
            print("   burst %d at %d: %s, %d bytes, the film's own: %s" % (i, at, st, len(b), b == FILM[at:at + len(b)]))
        at += len(b)
        took += len(b)
    check(ok, "24 bursts are the film, byte for byte (%.0f MB)" % (took / MB))
    time.sleep(1.5)
    a, named = summary("bursts")
    check(max(r.get("asked", 0) for r in a) <= PIECE, "no request named more than 64 MB")
    check(named <= took + PIECE + 2,
          "Google was asked for no more than was taken, give or take one piece (%.0f MB named, %.0f MB taken)" % (named / MB, took / MB))
    check(len(a) <= 12, "and it was asked %d times for the player's 25 requests" % len(a))
    kept_end = a[-1]["first"] + a[-1]["asked"]

    print("64 KB blocks: inside what is kept, far from it, one after another, and on from a kept piece")
    tell("phase=blocks")
    ok = True
    for k in range(40):
        o = at - 20 * MB + k * 131072
        st, h, b = ask("bytes=%d-%d" % (o, o + 65535))
        ok = ok and st == 206 and b == FILM[o:o + 65536]
    check(ok, "40 blocks behind the read are right")
    inside = len(asks("blocks"))
    check(inside <= 2, "and Google was asked %d times for them" % inside)
    far = 250 * MB
    st, h, b = ask("bytes=%d-%d" % (far, far + 65535))
    check(st == 206 and b == FILM[far:far + 65536], "a block far away is right")
    a = asks("blocks")
    check(a[-1].get("asked") == 65536, "and was asked of Google as it is (%s bytes)" % a[-1].get("asked"))
    before = len(a)
    ok = True
    for k in range(1, 60):
        o = far + k * 65536
        st, h, b = ask("bytes=%d-%d" % (o, o + 65535))
        ok = ok and st == 206 and b == FILM[o:o + 65536] and h.get("Content-Range") == "bytes %d-%d/%d" % (o, o + 65535, SIZE)
    check(ok, "59 more, one after another, are right")
    more = len(asks("blocks")) - before
    check(more <= 2, "and Google was asked %d times for them, not once for each" % more)
    before = len(asks("blocks"))
    ok = True
    for k in range(30):
        o = kept_end + k * 65536
        st, h, b = ask("bytes=%d-%d" % (o, o + 65535))
        ok = ok and st == 206 and b == FILM[o:o + 65536]
    check(ok, "30 blocks on from the end of a kept piece are right")
    more = len(asks("blocks")) - before
    check(more <= 2, "and Google was asked %d times for them" % more)
    summary("blocks")

    print("A skip, the file's end, odd requests")
    tell("phase=skip")
    at = int(SIZE * 0.7)
    ok = True
    for i in range(6):
        st, h, b = ask("bytes=%d-%d" % (at, SIZE - 1), take=9 * MB)
        ok = ok and st == 206 and b == FILM[at:at + len(b)] and len(b) == min(9 * MB, SIZE - at)
        at += len(b)
    check(ok, "bursts after a skip are right")
    st, h, b = ask("bytes=%d-" % (SIZE - 40 * MB))
    check(st == 206 and b == FILM[SIZE - 40 * MB:], "from 40 MB before the end to the end: %d bytes" % len(b))
    st, h, b = ask("bytes=-5000")
    check(st == 206 and b == FILM[-5000:] and h.get("Content-Range") == "bytes %d-%d/%d" % (SIZE - 5000, SIZE - 1, SIZE),
          "the last 5000 bytes")
    st, h, b = ask("bytes=100-200")
    check(st == 206 and b == FILM[100:201], "bytes=100-200")
    st, h, b = ask("bytes=%d-%d" % (5 * MB, 30 * MB - 1))
    check(st == 206 and b == FILM[5 * MB:30 * MB], "a 25 MB request that ends inside the film")
    st, h, b = ask(None)
    check(st == 200 and b == FILM and h.get("Content-Length") == str(SIZE), "no range at all: the whole film (%s, %d bytes)" % (st, len(b)))
    st, h, b = ask("bytes=%d-" % (SIZE + 5))
    check(st == 416, "past the end: %s" % st)
    st, h, b = ask(None, method="HEAD")
    check(st == 200 and h.get("Content-Length") == str(SIZE) and b == b"", "HEAD: %s, %s" % (st, h.get("Content-Length")))
    st, h, b = ask("bytes=0-1", marked=False)
    check(st == 401, "without the film's mark: %s" % st)
    a, _ = summary("skip")
    check(max(r.get("asked", 0) for r in a) <= PIECE, "no request named more than 64 MB")

    print("Three readers at once, two at the same place")
    say("shut", "SHUT")
    tell("phase=two")
    out = {}

    def reader(name, o, n):
        out[name] = ask("bytes=%d-%d" % (o, SIZE - 1), take=n)

    ts = [threading.Thread(target=reader, args=("a", 60 * MB, 30 * MB)), threading.Thread(target=reader, args=("b", 60 * MB, 30 * MB)),
          threading.Thread(target=reader, args=("c", 150 * MB, 30 * MB))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    check(out["a"][2] == FILM[60 * MB:90 * MB] and out["b"][2] == FILM[60 * MB:90 * MB] and out["c"][2] == FILM[150 * MB:180 * MB],
          "all three are right")
    a, named = summary("two")
    check(named <= 60 * MB + 2 * PIECE, "the two at one place shared what Google sent (%.0f MB named for 60 MB of film)" % (named / MB))

    print("Google's line drops every 3 MB")
    say("shut", "SHUT")
    tell("phase=drop&drop=%d" % (3 * MB))
    st, h, b = ask("bytes=%d-%d" % (10 * MB, SIZE - 1), take=40 * MB)
    check(st == 206 and b == FILM[10 * MB:50 * MB], "40 MB through a line that drops are right")
    tell("drop=0")
    time.sleep(0.5)
    a, named = summary("drop")
    came = sum(r.get("sent", 0) for r in a)
    check(named <= 3 * came + PIECE,
          "after a drop Google is asked for 8 MB, not the rest of the piece again (%.0f MB named, %.0f MB sent)" % (named / MB, came / MB))

    print("The sign-in runs out")
    say("shut", "SHUT")
    tell("phase=signin&dead=1")
    st, h, b = ask("bytes=%d-%d" % (100 * MB, SIZE - 1), take=20 * MB)
    check(st == 206 and b == FILM[100 * MB:120 * MB], "20 MB with a sign-in Google turns down first are right")
    a, _ = summary("signin")
    check(any(r["status"] == 401 for r in a) and any(r["status"] == 206 and r["token"] == "good-2" for r in a),
          "turned down, then sent with a new one")

    print("Google's daily limit")
    say("shut", "SHUT")
    tell("phase=limit&limit=1")
    st, h, b = ask("bytes=%d-%d" % (200 * MB, SIZE - 1), take=MB)
    time.sleep(0.5)
    check(st == 503 and any("limit" in x for x in heard), "503, and the window is told (%s)" % (heard[-1] if heard else "nothing"))
    n = len(asks("limit"))
    st, h, b = ask("bytes=0-1")
    check(st == 503 and len(asks("limit")) == n == 1, "asked again: 503, and Google was asked once in all (%d)" % len(asks("limit")))
    tell("phase=cleared&limit=0")
    say("letgo", "LETGO")
    st, h, b = ask("bytes=%d-%d" % (200 * MB, SIZE - 1), take=5 * MB)
    check(st == 206 and b == FILM[200 * MB:205 * MB], "cleared: it comes again")

    print("Shut: what is on its way is let go")
    tell("phase=shut&mbps=40")
    st, h, b = ask("bytes=%d-%d" % (20 * MB, SIZE - 1), take=MB)
    say("shut", "SHUT")
    time.sleep(1.0)
    n1 = sum(r.get("sent", 0) for r in asks("shut"))
    time.sleep(1.5)
    n2 = sum(r.get("sent", 0) for r in asks("shut"))
    done = [r for r in asks("shut") if "sent" in r]
    check(st == 206 and n1 == n2 and len(done) == len(asks("shut")) and n2 < 8 * MB,
          "nothing more comes from Google once the film is shut (%.1f MB of the 8 MB asked for had come)" % (n2 / MB))
    tell("mbps=0")
    print("  " + say("tally", "TALLY")[6:])
    everything = asks()
    most = max(r.get("asked", 0) for r in everything)
    check(most <= PIECE, "in all: %d requests to Google, the most in one %.0f MB" % (len(everything), most / MB))
    # (A server of Google's that packs a file counts the range in the packed copy: see real.py.)
    packed = [r for r in everything if r.get("takes") != "identity"]
    check(not packed, "and each asked for the film as it is, never packed" + (": \"%s\"" % packed[0].get("takes") if packed else ""))
    print("passed" if not fails[0] else "FAILED: %d of its checks" % fails[0])
    return 1 if fails[0] else 0


if __name__ == "__main__":
    sys.exit(main())
