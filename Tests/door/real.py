#!/usr/bin/env python3
"""The door, against one of Google's own servers.

    real.py <the door's host> [-v]

The stand-in (standin.py) is this repository's own idea of how Google answers. This asks the door for a public
file on Google's download servers the way the player asks (they answer as Drive's do: over HTTP/2, with a real
certificate, the header names in small letters, a part of the file at a request), and compares every byte that
comes with the same part fetched straight from Google.

It isn't Drive: nobody signs in, and no daily limit is met. What it shows is that the door's own line to a server
of Google's carries a file right, a piece at a time.

When Google can't be reached from here, or the file changes while it is read, it says so and passes: neither is
the door's fault. Standard library only (Apple's /usr/bin/python3, 3.9).
"""
import http.client
import subprocess
import sys
import threading
import time
import urllib.request
from urllib.parse import urlparse

FILE = "https://dl.google.com/dl/cloudsdk/channels/rapid/google-cloud-sdk.zip"
MB = 1 << 20


def straight(first, last):
    """(the part itself, the file's whole size), asked of Google with nothing between."""
    r = urllib.request.Request(FILE, headers={"Range": "bytes=%d-%d" % (first, last)})
    with urllib.request.urlopen(r, timeout=60) as a:
        size = int((a.headers.get("Content-Range") or "/0").rsplit("/", 1)[1])
        return a.read(), size


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    loud = "-v" in sys.argv[2:]
    print("The door, against one of Google's own servers (%s)" % urlparse(FILE).hostname)
    try:
        two, size = straight(0, 1)
    except Exception as e:  # no internet here, or Google's file has moved
        print("  not run: Google's file can't be had from here (%s)" % e)
        return 0
    if len(two) != 2 or size < 40 * MB:
        print("  not run: Google's file isn't what it was (%d bytes)" % size)
        return 0
    host = subprocess.Popen([sys.argv[1], "host", FILE, "real"] + (["notes"] if loud else []),
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, universal_newlines=True)
    try:
        return run(host, size, loud)
    finally:
        try:
            host.stdin.write("quit\n")
            host.stdin.flush()
        except (OSError, ValueError):
            pass
        try:
            host.wait(timeout=5)
        except subprocess.TimeoutExpired:
            host.kill()


def run(host, size, loud):
    found, lines = {}, []

    def pump():
        for line in host.stdout:
            line = line.rstrip("\n")
            if line.startswith("URL "):
                found["url"] = urlparse(line[4:])
            elif line.startswith("MARK "):
                found["mark"] = line[5:].split(" ")
            else:
                lines.append(line)
            if loud:
                print("   door:", line[:180])

    threading.Thread(target=pump, daemon=True).start()
    end = time.time() + 20
    while not ("url" in found and "mark" in found):
        if time.time() > end or host.poll() is not None:
            print("  FAILED  the door didn't open")
            return 1
        time.sleep(0.05)
    url, mark = found["url"], found["mark"]
    fails = [0]

    def ask(rng, take=None):
        """(status, Content-Range, what came): [take] bytes at most, then the line is closed, as the player closes it."""
        c = http.client.HTTPConnection(url.hostname, url.port, timeout=90)
        c.request("GET", url.path, headers={"Range": rng, mark[0]: mark[1]})
        r = c.getresponse()
        body = b""
        while take is None or len(body) < take:
            d = r.read(MB if take is None else min(MB, take - len(body)))
            if not d:
                break
            body += d
        c.close()
        return r.status, r.getheader("Content-Range"), body

    def same(what, rng, first, count, take=None, names=None):
        """One request to the door, and the same part straight from Google."""
        st, cr, got = ask(rng, take)
        try:
            want, now = straight(first, first + count - 1)
        except Exception as e:
            print("  not run: %s (Google couldn't be reached to compare: %s)" % (what, e))
            return
        if now != size:
            print("  not run: %s (Google's file changed meanwhile)" % what)
            return
        ok = st == 206 and got == want and len(got) == count and (names is None or cr == names)
        print(("  ok      " if ok else "  FAILED  ") + "%s: %s, %s, %d bytes%s" % (
            what, st, cr, len(got), "" if got == want else ", and they aren't Google's"), flush=True)
        if not ok:
            fails[0] += 1

    whole = "bytes %%d-%d/%d" % (size - 1, size)
    same("the first two bytes", "bytes=0-1", 0, 2, names="bytes 0-1/%d" % size)
    same("from the start, 10 MB, then the player hangs up", "bytes=0-", 0, 10 * MB, take=10 * MB, names=whole % 0)
    same("on from there, 6 MB", "bytes=%d-" % (10 * MB), 10 * MB, 6 * MB, take=6 * MB, names=whole % (10 * MB))
    far = (size * 3 // 5) & ~0xFFFF
    same("a skip, 3 MB", "bytes=%d-" % far, far, 3 * MB, take=3 * MB, names=whole % far)
    block = (size // 3) & ~0xFFFF
    same("a 64 KB block somewhere else", "bytes=%d-%d" % (block, block + 65535), block, 65536,
         names="bytes %d-%d/%d" % (block, block + 65535, size))
    same("the file's last 64 KB", "bytes=%d-" % (size - 65536), size - 65536, 65536, names=whole % (size - 65536))
    same("bytes=-5000", "bytes=-5000", size - 5000, 5000, names=whole % (size - 5000))
    host.stdin.write("tally\n")
    host.stdin.flush()
    until = time.time() + 5
    said = ""
    while time.time() < until and not said:
        said = next((l for l in lines if l.startswith("TALLY ")), "")
        time.sleep(0.05)
    print("  " + (said[6:] or "(the door said nothing of what it asked)"))
    print("passed" if not fails[0] else "FAILED: %d of its checks" % fails[0])
    return 1 if fails[0] else 0


if __name__ == "__main__":
    sys.exit(main())
