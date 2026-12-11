#!/usr/bin/python3
"""The Mac Studio's converter (relay/relay.py) converting a film with ffmpeg, against the stand-in for Google Drive
(standin.py). Tests/door/run.sh runs it after the player's part, with the same stand-in.

The converter's own tests (relay/tests) put a list where Google is and have no ffmpeg anywhere. This is the real
ffmpeg, reading a film the way it reads one (it asks for "from here to the end", and jumps about to find the film's
index), through the converter's /film line. The stand-in's list says what Google would have been asked: nothing
bigger than a piece, whatever ffmpeg asked for.

    converter.py <the stand-in's port> <the stand-in's list> <a folder to work in>

It uses nothing of the converter that runs on this Mac: its own port, its own folder, its own log.
Apple's /usr/bin/python3 (3.9), standard library only.
"""
import http.client
import json
import os
import sys
import threading
import time
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "relay"))
import relay  # noqa: E402

PIECE = 64 << 20
failures = [0]


def check(ok, what):
    print(("  ok      " if ok else "  FAILED  ") + what, flush=True)
    if not ok:
        failures[0] += 1
    return ok


def megabytes(n):
    return relay.megabytes(n)


class Standin:
    def __init__(self, port, listing):
        self.port, self.listing = port, listing

    def tell(self, what):
        urllib.request.urlopen("http://127.0.0.1:%d/control?%s" % (self.port, what), timeout=5).read()

    def asks(self, phase=None):
        """What it was sent ([phase]: in the parts whose name starts so; the player's part of the test wrote into
        the same list, so this one's are all "converter-..."), each with how much went out."""
        rows, order = {}, []
        with open(self.listing) as f:
            for line in f:
                try:
                    j = json.loads(line)
                except ValueError:
                    continue
                if j.get("done"):
                    if j["n"] in rows:
                        rows[j["n"]]["sent"] = j.get("sent", 0)
                    continue
                rows[j["n"]] = j
                order.append(j["n"])
        return [rows[n] for n in order if phase is None or rows[n].get("phase", "").startswith(phase)]


def until(seconds, done):
    end = time.time() + seconds
    while time.time() < end:
        if done():
            return True
        time.sleep(0.25)
    return done()


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    google = Standin(int(argv[1]), argv[2])
    work = argv[3]
    relay.DRIVE = "http://127.0.0.1:%d/film/%%s" % google.port
    relay.ROOT = os.path.join(work, "converted")
    relay.LOG = os.path.join(work, "converter.log")
    os.makedirs(relay.ROOT, exist_ok=True)
    server = relay.Server(("127.0.0.1", 0), relay.Handler)
    relay.PORT = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def get(path, token=None, timeout=120):
        c = http.client.HTTPConnection("127.0.0.1", relay.PORT, timeout=timeout)
        c.request("GET", path, headers={"Authorization": "Bearer " + token} if token else {})
        r = c.getresponse()
        body = r.read()
        c.close()
        try:
            return r.status, json.loads(body or b"{}")
        except ValueError:
            return r.status, body

    def parts(sid):
        status, body = get("/s/%s/index.m3u8" % sid)
        return body.count(b"#EXTINF") if status == 200 and isinstance(body, bytes) else 0

    def bounded(phase, at_most=60):
        a = google.asks(phase)
        most = max([r.get("asked", 0) for r in a] or [0])
        print("  Google was asked %d times, for %s in all (the most in one: %s), and sent %s"
              % (len(a), megabytes(sum(r.get("asked", 0) for r in a)), megabytes(most),
                 megabytes(sum(r.get("sent", 0) for r in a))), flush=True)
        check(bool(a), "Google was asked at all")
        check(most <= PIECE, "no request named more than a piece (%s)" % megabytes(PIECE))
        check(len(a) <= at_most, "and it was asked no more than %d times (%d)" % (at_most, len(a)))
        return a

    print("The converter: ffmpeg converts a film whose index is at its end, from twenty seconds in", flush=True)
    # (Sent at 64 Mbit/s, so the film lasts the test: ffmpeg takes it as fast as it comes.)
    google.tell("phase=converter-play&dead=0&drop=0&limit=0&busy=0&lag=0&mbps=64")
    status, body = get("/start?id=tail&from=20&max=1080", "good-1")
    sid = body.get("session") if status == 200 and isinstance(body, dict) else None
    if not check(bool(sid), "it starts (the converter answered %s%s)" % (status, "" if sid else ": %s" % body)):
        print("FAILED")
        return 1
    had = parts(sid)
    check(had >= 2, "its first parts are there (%d)" % had)
    time.sleep(6)
    check(parts(sid) > had, "and it goes on converting (%d parts)" % parts(sid))
    bounded("converter-play")

    print("The sign-in the Mac Pro lent runs out", flush=True)
    google.tell("phase=converter-signin&dead=1")
    refused = until(40, lambda: any(r.get("status") == 401 for r in google.asks("converter-signin")))
    check(refused, "Google turns it down")
    status, body = get("/token?id=tail", "good-2")
    check(status == 200 and isinstance(body, dict) and body.get("taken") == 1, "the Mac Pro's new one is taken (%s)" % body)
    carried = until(20, lambda: any(r.get("status") == 206 and r.get("token") == "good-2" for r in google.asks("converter-signin")))
    check(carried, "and the piece comes with it")
    had = parts(sid)
    check(until(20, lambda: parts(sid) > had), "the conversion carries on")
    bounded("converter-signin")

    print("Google's daily limit for the film", flush=True)
    google.tell("phase=converter-limit&limit=1")

    def why():
        status, body = get("/why?id=tail")
        return body if status == 200 and isinstance(body, dict) else {}

    told = until(60, lambda: why().get("word") == "limit")
    check(told, "the Mac Pro can ask why it stopped, and is told the daily limit (\"%s\")" % why().get("said", ""))
    time.sleep(3)
    before = len(google.asks())
    status, body = get("/start?id=tail&from=0&max=1080", "good-2")
    check(status == 502 and isinstance(body, dict) and body.get("word") == "limit" and len(google.asks()) == before,
          "asked to start it again, the converter says so by itself: Google isn't asked (it answered %s)" % status)
    a = google.asks("converter-limit")
    check(len(a) <= 3, "Google was asked %d times in all once it said so, not again and again" % len(a))
    google.tell("limit=0")

    print("What the converter writes in its log, against the stand-in's own list", flush=True)
    with relay.lock:
        relay.stop(sid)
    with open(relay.LOG, encoding="utf-8") as f:
        lines = [l.strip() for l in f if "asked Google" in l]
    theirs = google.asks("converter-")
    print("  " + (lines[-1].split(" ", 2)[-1] if lines else "(nothing)"), flush=True)
    want = "asked Google %d times for %s in all" % (len(theirs), megabytes(sum(r.get("asked", 0) for r in theirs)))
    check(bool(lines) and want in lines[-1], "the stand-in counted the same: %s" % want)
    packed = [r for r in theirs if r.get("takes") != "identity"]
    check(not packed, "and each asked for the film as it is, never packed" + (": \"%s\"" % packed[0].get("takes") if packed else ""))
    server.shutdown()
    print("passed" if not failures[0] else "FAILED: %d of its checks" % failures[0], flush=True)
    return 0 if not failures[0] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
