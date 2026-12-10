#!/usr/bin/python3
"""The meeting point between the iPhone remote (Woodruff Remote) and the Mac Pro (Woodruff Watch), on the Mac Studio.

Both reach it from anywhere through Tailscale Funnel (https://<the Mac Studio>.ts.net, which hands requests to this
port on 127.0.0.1); every request carries the remote key (header X-Remote-Key), built into both apps from
~/Developer/macproshows-keys.txt ("remote.key=..."). Nothing else is reachable through it: the converter and the app's
updates (relay.py) stay on the home network.

The Mac Pro:  GET  /mac/stream   what the phone asked, as it's asked: one JSON command a line on one open answer
              GET  /mac/wait     the older way: waits (25 s at most) for what the phone asked, a JSON list of commands
              POST /mac/state    what it's playing, where, the volume, whether it's locked; a current app sends it
                                 every few seconds, which is how this knows the Mac Pro is still there
              POST /mac/pong     a phone's ping, handed back (the phone times the round trip)
              POST /mac/library  its movies and shows, for the phone to browse
              POST /mac/reply    the answer to a question the phone asked (/phone/ask)
              GET  /app/version, /app/download   its own updates (as relay.py serves them at home)
The phone:    GET  /phone/ws     a WebSocket: its commands in, the Mac Pro's state out as it changes
              GET  /phone/state  the Mac Pro's state, and whether it's there (for when the WebSocket is down)
              GET  /phone/library
              POST /phone/cmd    a command, or {"batch": [...]} several (the trackpad sends its moves this way)
              POST /phone/ask    a question for the Mac Pro (its episodes of a show): waits 15 s at most for the reply
              POST /phone/wake   wakes a sleeping Mac Pro over the home network (wol.py)

On the home network the phone talks to the Mac Pro directly (Shared/Direct.swift) and this is only the way in from
elsewhere, and the one that can wake it.

Runs under Apple's /usr/bin/python3 (3.9), standard library only, as a LaunchAgent (relay/install.sh). Its tests:
python3 -m unittest discover -s relay/tests
"""
import base64
import hashlib
import hmac
import http.server
import json
import os
import socketserver
import threading
import time
import uuid
from urllib.parse import urlparse, quote

import wol

PORT = 8792
KEYS = os.path.expanduser("~/Developer/macproshows-keys.txt")
LOG = os.path.expanduser("~/Library/Logs/macproshows-remote.log")
# The Mac Pro's app updates, as relay.py serves them on the home network (publish.sh puts them here): the same here,
# behind the key, so the Mac Pro updates from anywhere.
RELEASE = os.path.expanduser("~/Library/Application Support/macproshows-release")
WAIT = 25

# Whether the Mac Pro is there is judged only by what comes from it (its state, a stream opened, a reply): never by
# what's written to it, which a connection to a Mac that has dropped off the network takes without complaint for a
# long while. A current app (its state says "proto": 2) sends its state every few seconds; the one before it sent it
# only every fifteen, so it's given longer.
ONLINE = 10
ONLINE_OLD = 40
# How often each open line says it's alive when there's nothing else to say, in seconds. Both ends are told the
# figure (the stream's X-Beat header, "beat" in what the phone is sent), so each knows how long a silence means the
# line is dead and it should connect again.
BEAT = 1
PHONE_BEAT = 1
WOL_PORT = 9

# The iPhone app, to install from anywhere (remote-ios/build.sh makes it): a page with one button, at
# /install/<install.key>/ (its own key from the keys file, so the link never carries the remote's key).
IPA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "remote-ios", "build", "WoodruffRemote.ipa")
IPA_BUILD = os.path.join(os.path.dirname(IPA), "BUILD")

# The Mac Pro's library, kept on disk so a restart of this doesn't empty the phone's Watch page.
SAVED = os.path.expanduser("~/Library/Application Support/macproshows-remote/library.json")
# The Mac Pro's network cards, as it last told them, kept on disk for the same reason: it has to be woken while
# it's asleep and saying nothing.
SAVED_MAC = os.path.expanduser("~/Library/Application Support/macproshows-remote/mac.json")

cond = threading.Condition()
queue = []          # (when, command) waiting for the Mac Pro
replies = {}        # reply id -> answer
pongs = {}          # a connected phone's id -> the pings the Mac Pro has handed back for it
# "seen" is when something last came from the Mac Pro; "lan" its network cards (wol.clean), for waking it.
# "told" is what the log last had of the Mac Pro's own word of itself (told(), below).
state = {"value": {}, "library": {"movies": [], "shows": []}, "seen": 0.0, "asked": 0.0, "version": 0, "stream": 0,
         "lan": [], "told": ""}

# What may still be done a little late (the Mac Pro away for a moment, then back): what the phone asked to play, a
# seek, the volume. Everything else is of the moment (the pointer, a key, the password to unlock with) and is never
# done late: it's dropped once it's 2.5 seconds old, and not kept at all while the Mac Pro isn't there.
LATER = {"toggle", "seek", "seekTo", "close", "fullscreen", "play", "open", "playFile", "volume", "setVolume", "mute",
         "sendLibrary", "setText", "episodes"}


# What the log says was asked of the Mac Pro, and whether it was handed on: its display, its sleep and its lock, by
# name only (never what came with it: an unlock carries the password). With the Mac Pro's own word of itself (told),
# that's what there is to read when its screen shows nothing: nobody logs in to the Mac Pro to look. (On the home
# network the phone asks the Mac Pro straight, and nothing of that passes here: the Mac Pro says so itself.)
NOTED = ("wake", "displayWake", "displaySleep", "sleep", "lock", "unlock", "update")


def noted(c):
    """The name of what [c] asks, when the log keeps it; else None."""
    op = c.get("op") if isinstance(c, dict) else None
    return op if isinstance(op, str) and op in NOTED else None


def told(value):
    """The Mac Pro's word of itself, for the log: "build 82, display lit, unlocked, sees SNY 1920×1080 60 Hz, wakes
    for the network"."""
    if not isinstance(value, dict):
        return ""
    words = []
    build = value.get("build")
    if isinstance(build, int) and not isinstance(build, bool):
        words.append("build %d" % build)
    if isinstance(value.get("asleep"), bool):
        words.append("display dark" if value["asleep"] else "display lit")
    if isinstance(value.get("locked"), bool):
        words.append("locked" if value["locked"] else "unlocked")
    screens = value.get("screens")
    if isinstance(screens, list):
        seen = [s[:40] for s in screens if isinstance(s, str)][:8]
        words.append("sees " + (", ".join(seen) if seen else "no screen"))
    elif words:
        words.append("doesn't say which screens it sees")
    # (Whether the Mac Studio can wake it once it sleeps: the phone offers to sleep and wake it only then.)
    if isinstance(value.get("womp"), bool):
        words.append("wakes for the network" if value["womp"] else "doesn't wake for the network")
    # (One line of the log, whatever the screen calls itself.)
    return "".join(ch for ch in ", ".join(words) if ch.isprintable())


def push(cmds):
    """Commands for the Mac Pro (with `cond` held)."""
    now = time.time()
    here = online()
    for c in cmds:
        if not isinstance(c, dict):
            continue
        op = c.get("op")
        kept = here or (isinstance(op, str) and op in LATER)
        if kept:
            queue.append((now, c))
        if noted(c):
            log("asked of the Mac Pro: %s%s" % (op, "" if kept else ", which isn't there: not kept"))
    del queue[:-500]
    cond.notify_all()


def take():
    """What's waiting and still fresh (with `cond` held)."""
    now = time.time()
    got = []
    for t, c in queue:
        op = c.get("op")
        fresh = now - t < (20 if isinstance(op, str) and op in LATER else 2.5)
        if fresh:
            got.append(c)
        if noted(c):
            log("%s: %s" % ("handed to the Mac Pro" if fresh else "too old to hand to the Mac Pro (%.1f s)" % (now - t), op))
    del queue[:]
    return got


def window():
    """How long a Mac Pro that says nothing still counts as there, in seconds (see ONLINE)."""
    value = state["value"]
    proto = value.get("proto") if isinstance(value, dict) else None
    return ONLINE if isinstance(proto, (int, float)) and proto >= 2 else ONLINE_OLD


def online():
    """Whether the Mac Pro is there: something came from it within its window."""
    return time.time() - state["seen"] < window()


def heard():
    """Something just came from the Mac Pro, so it's there (with `cond` held). When that's news the phones are told
    at once, and the log says how long it had said nothing (the place to look when the remote has been losing it)."""
    was = online()
    before = state["seen"]
    state["seen"] = time.time()
    if not was:
        log("the Mac Pro is back after %.1f s of silence" % (state["seen"] - before) if before else "the Mac Pro is here")
        changed()


def changed():
    """The Mac Pro's state or library changed: the phones' streams send it (with `cond` held)."""
    state["version"] += 1
    cond.notify_all()


def load_library():
    try:
        with open(SAVED) as f:
            state["library"] = json.load(f)
    except (OSError, ValueError):
        pass


def load_mac():
    """The Mac Pro's network cards as they were last kept (nothing, when none were)."""
    try:
        with open(SAVED_MAC) as f:
            state["lan"] = wol.clean(json.load(f))
    except (OSError, ValueError):
        pass


def save_mac(cards):
    try:
        os.makedirs(os.path.dirname(SAVED_MAC), exist_ok=True)
        with open(SAVED_MAC + ".new", "w") as f:
            json.dump(cards, f)
        os.replace(SAVED_MAC + ".new", SAVED_MAC)
    except OSError as e:
        log("couldn't keep the Mac Pro's network cards: %s" % e)


def save_library(lib):
    try:
        os.makedirs(os.path.dirname(SAVED), exist_ok=True)
        with open(SAVED + ".new", "w") as f:
            json.dump(lib, f)
        os.replace(SAVED + ".new", SAVED)
    except OSError as e:
        log("couldn't keep the library: %s" % e)


def log(words):
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + words + "\n")


def keyfile(name):
    """The value of the line "name=..." in the keys file; "" when it isn't there."""
    try:
        with open(KEYS) as f:
            for line in f:
                if line.startswith(name + "="):
                    return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return ""


def remote_key():
    return keyfile("remote.key")


PAGE = """<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Woodruff Remote</title><style>
body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;
font-family:-apple-system,system-ui,sans-serif;color:#fff;background:linear-gradient(#38536f,#1d3350,#08111f)}
a{background:#fff;color:#08111f;text-decoration:none;font-weight:600;font-size:19px;padding:15px 34px;border-radius:30px}
p{color:#a8d4f5;font-size:14px;margin:0 24px;text-align:center}</style></head><body>
<h1 style="margin:0;font-size:28px">Woodruff Remote</h1><p>Build %(build)s</p>
<a href="itms-services://?action=download-manifest&amp;url=%(manifest)s">Install</a>
<p>Tap Install, then Install again when iOS asks. It appears on your Home Screen as Remote.</p></body></html>"""

MANIFEST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
<key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>%(ipa)s</string></dict></array>
<key>metadata</key><dict><key>bundle-identifier</key><string>com.blakew316.macproshows.remote</string>
<key>bundle-version</key><string>%(build)s</string><key>kind</key><string>software</string>
<key>title</key><string>Woodruff Remote</string></dict></dict></array></dict></plist>"""


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    # Each command and each state goes out the moment it's written, never held back to be sent with the next.
    disable_nagle_algorithm = True

    def log_message(self, *a):
        pass

    def answer(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def allowed(self):
        key = remote_key()
        given = self.headers.get("X-Remote-Key", "")
        return bool(key) and hmac.compare_digest(key.encode(), given.encode())

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > 4_000_000:
            return {}
        try:
            return json.loads(self.rfile.read(n).decode())
        except ValueError:
            return {}

    def raw(self, code, data, kind):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def install(self, path):
        parts = path.strip("/").split("/")
        token = keyfile("install.key")
        if len(parts) < 2 or not token or not hmac.compare_digest(token.encode(), parts[1].encode()):
            return self.raw(404, b"Not here.", "text/plain")
        base = keyfile("remote.url").rstrip("/") + "/install/" + token
        try:
            with open(IPA_BUILD) as f:
                build = f.read().strip()
        except OSError:
            build = "?"
        name = parts[2] if len(parts) > 2 else ""
        if name == "":
            page = PAGE % {"build": build, "manifest": quote(base + "/manifest.plist", safe="")}
            return self.raw(200, page.encode(), "text/html; charset=utf-8")
        if name == "manifest.plist":
            log("install: manifest")
            return self.raw(200, (MANIFEST % {"ipa": base + "/app.ipa", "build": build}).encode(), "text/xml")
        if name == "app.ipa":
            log("install: app %s" % build)
            try:
                with open(IPA, "rb") as f:
                    return self.raw(200, f.read(), "application/octet-stream")
            except OSError:
                return self.raw(404, b"Not built yet.", "text/plain")
        return self.raw(404, b"Not here.", "text/plain")

    # MARK: Streams

    def mac_stream(self):
        """The Mac Pro's commands as they come, one JSON line each, on one open answer (no asking again between
        them, as /mac/wait needs). A line "{}" every BEAT seconds says the line's alive; the X-Beat header says how
        often, so the Mac Pro knows what silence means. A newer stream ends this one. So does the Mac Pro going
        quiet (nothing from it for its window): the line is taken for dead and nothing more is taken off the
        queue for it, so what's waiting is there for the stream the Mac Pro opens next."""
        with cond:
            state["stream"] += 1
            me = state["stream"]
            heard()
            cond.notify_all()
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        # (No sniffing: URLSession holds back the first bytes of an answer it means to sniff.)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Beat", str(BEAT))
        self.end_headers()
        try:
            while True:
                due = time.time() + BEAT
                with cond:
                    while state["stream"] == me and online() and not queue:
                        left = due - time.time()
                        if left <= 0:
                            break
                        cond.wait(left)
                    if state["stream"] != me or not online():
                        break
                    got = take()
                data = ("".join(json.dumps(c) + "\n" for c in got) if got else "{}\n").encode()
                self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
                self.wfile.flush()
            self.wfile.write(b"0\r\n\r\n")
        except (OSError, ValueError):
            pass
        self.close_connection = True

    def phone_ws(self):
        """The phone's WebSocket: its commands in; out, the Mac Pro's state when it changes and when the Mac Pro
        comes or goes ({"online": ..., "state": ..., "beat": ...}), never for each command: the trackpad sends sixty
        a second. When there's nothing to say for PHONE_BEAT seconds, a short {"online": ..., "beat": ...} says the
        line's alive ("beat" is how often, so the phone knows what silence means). A ping ({"op": "ping", "t": ...})
        goes to the Mac Pro marked with this phone's id and comes back to this phone alone as {"pong": t}."""
        key = self.headers.get("Sec-WebSocket-Key", "")
        if self.headers.get("Upgrade", "").lower() != "websocket" or not key:
            return self.answer(400, {"error": "websocket only"})
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.flush()
        self.close_connection = True
        sock = self.connection
        out = threading.Lock()
        done = threading.Event()
        me = uuid.uuid4().hex
        with cond:
            pongs[me] = []

        def send(text, op=1):
            data = text.encode() if isinstance(text, str) else text
            head = bytes([0x80 | op])
            n = len(data)
            head += bytes([n]) if n < 126 else (bytes([126]) + n.to_bytes(2, "big") if n < 65536 else bytes([127]) + n.to_bytes(8, "big"))
            with out:
                sock.sendall(head + data)

        def states():
            sent, told, due = -1, None, 0.0   # the version last sent, what it said of the Mac Pro, the next beat
            try:
                while not done.is_set():
                    with cond:
                        while True:
                            now = time.time()
                            here = online()
                            news = state["version"] != sent or here != told
                            if news or now >= due or pongs[me] or done.is_set():
                                break
                            # Until the beat, or the moment a silent Mac Pro stops counting as there.
                            wait = due - now
                            if here:
                                wait = min(wait, state["seen"] + window() - now)
                            cond.wait(max(wait, 0.01))
                        msgs = [json.dumps({"pong": t}) for t in pongs[me]]
                        del pongs[me][:]
                        if news:
                            sent, told = state["version"], here
                            msgs.append(json.dumps({"online": here, "state": state["value"], "beat": PHONE_BEAT}))
                        elif now >= due:
                            msgs.append(json.dumps({"online": here, "beat": PHONE_BEAT}))
                        if msgs:
                            due = now + PHONE_BEAT
                    for msg in msgs:
                        send(msg)
            except OSError:
                pass
            done.set()

        t = threading.Thread(target=states, daemon=True)
        t.start()
        try:
            while not done.is_set():
                b1, b2 = self.rfile.read(1), self.rfile.read(1)
                if not b1 or not b2:
                    break
                op = b1[0] & 0x0F
                n = b2[0] & 0x7F
                if n == 126:
                    n = int.from_bytes(self.rfile.read(2), "big")
                elif n == 127:
                    n = int.from_bytes(self.rfile.read(8), "big")
                if n > 1_000_000:
                    break
                mask = self.rfile.read(4) if b2[0] & 0x80 else b"\0\0\0\0"
                payload = bytes(c ^ mask[i % 4] for i, c in enumerate(self.rfile.read(n)))
                if op == 8:
                    break
                if op == 9:
                    send(payload, 10)
                    continue
                if op != 1:
                    continue
                try:
                    b = json.loads(payload.decode())
                except ValueError:
                    continue
                if not isinstance(b, dict):
                    continue
                cmds = b["batch"] if isinstance(b.get("batch"), list) else [b]
                for c in cmds:
                    if isinstance(c, dict) and c.get("op") == "ping":
                        c["ws"] = me
                with cond:
                    push(cmds)
        except (OSError, ValueError):
            pass
        done.set()
        with cond:
            cond.notify_all()
        t.join(5)
        with cond:
            pongs.pop(me, None)

    def do_GET(self):
        if self.path.startswith("/install/"):
            return self.install(urlparse(self.path).path)
        if not self.allowed():
            return self.answer(403, {"error": "no"})
        path = urlparse(self.path).path
        if path == "/mac/wait":
            deadline = time.time() + WAIT
            with cond:
                heard()
                while not queue and time.time() < deadline:
                    cond.wait(deadline - time.time())
                got = take() if online() else []
            return self.answer(200, got)
        if path == "/mac/stream":
            return self.mac_stream()
        if path == "/phone/ws":
            return self.phone_ws()
        if path in ("/app/version", "/app/download"):
            log("asked for %s" % path)
            name = "version.json" if path.endswith("version") else "app.zip"
            try:
                with open(os.path.join(RELEASE, name), "rb") as f:
                    data = f.read()
            except OSError:
                return self.answer(404, {})
            self.send_response(200)
            self.send_header("Content-Type", "application/json" if name.endswith("json") else "application/zip")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
            return
        if path == "/phone/latest":
            # The newest iPhone app, and the address that installs it (for the app's own Update button).
            token = keyfile("install.key")
            try:
                with open(IPA_BUILD) as f:
                    build = int(f.read().strip())
            except (OSError, ValueError):
                build = 0
            manifest = keyfile("remote.url").rstrip("/") + "/install/" + token + "/manifest.plist"
            return self.answer(200, {"build": build,
                                     "install": "itms-services://?action=download-manifest&url=" + quote(manifest, safe="")})
        if path == "/phone/state":
            with cond:
                return self.answer(200, {"online": online(), "state": state["value"]})
        if path == "/phone/library":
            with cond:
                lib = state["library"]
                # None here yet: the Mac Pro is asked for it (once a minute at most).
                if not lib.get("movies") and not lib.get("shows") and time.time() - state["asked"] > 60:
                    state["asked"] = time.time()
                    push([{"op": "sendLibrary"}])
                return self.answer(200, lib)
        self.answer(404, {})

    def do_POST(self):
        if not self.allowed():
            return self.answer(403, {"error": "no"})
        path = urlparse(self.path).path
        b = self.body()
        if not isinstance(b, dict):
            b = {}
        if path == "/mac/state":
            cards = wol.clean(b.get("lan"))
            word = told(b)
            with cond:
                # The same state again is the Mac Pro saying it's still there: nothing for the phones in that.
                if b != state["value"]:
                    state["value"] = b
                    changed()
                heard()
                keep = bool(cards) and cards != state["lan"]
                if keep:
                    state["lan"] = cards
                news = bool(word) and word != state["told"]
                if news:
                    state["told"] = word
            if keep:
                save_mac(cards)
            if news:
                log("the Mac Pro says: " + word)
            return self.answer(200, {"ok": True})
        if path == "/mac/pong":
            with cond:
                heard()
                asked = pongs.get(b.get("ws")) if isinstance(b.get("ws"), str) else None
                if asked is not None:
                    asked.append(b.get("t"))
                    cond.notify_all()
            return self.answer(200, {"ok": True})
        if path == "/mac/library":
            with cond:
                state["library"] = b
                heard()
                changed()
            save_library(b)
            log("library: %d movies, %d shows" % (len(b.get("movies", [])), len(b.get("shows", []))))
            return self.answer(200, {"ok": True})
        if path == "/mac/reply":
            with cond:
                heard()
                replies[b.get("reply", "")] = b.get("data")
                cond.notify_all()
            return self.answer(200, {"ok": True})
        if path == "/phone/cmd":
            with cond:
                push(b["batch"] if isinstance(b.get("batch"), list) else [b])
                here = online()
            return self.answer(200, {"ok": True, "online": here})
        if path == "/phone/ask":
            rid = uuid.uuid4().hex
            b["reply"] = rid
            deadline = time.time() + 15
            with cond:
                push([b])
                while rid not in replies and time.time() < deadline:
                    cond.wait(deadline - time.time())
                data = replies.pop(rid, None)
            if data is None:
                return self.answer(504, {"error": "The Mac Pro didn't answer."})
            return self.answer(200, data)
        if path == "/phone/wake":
            with cond:
                cards = list(state["lan"])
            sent = wol.wake(cards, WOL_PORT)
            log("wake: %d sent for %d network cards" % (sent, len(cards)))
            return self.answer(200, {"sent": sent})
        self.answer(404, {})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    load_library()
    load_mac()
    log("listening on 127.0.0.1:%d" % PORT)
    Server(("127.0.0.1", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
