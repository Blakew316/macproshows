#!/usr/bin/python3
"""The meeting point between the iPhone remote (Woodruff Remote) and the Mac Pro (Woodruff Watch), on the Mac Studio.

Both reach it from anywhere through Tailscale Funnel (https://<the Mac Studio>.ts.net, which hands requests to this
port on 127.0.0.1); every request carries the remote key (header X-Remote-Key), built into both apps from
~/Developer/macproshows-keys.txt ("remote.key=..."). Nothing else is reachable through it: the converter and the app's
updates (relay.py) stay on the home network.

The Mac Pro:  GET  /mac/wait     waits (25 s at most) for what the phone asked, a JSON list of commands
              POST /mac/state    what it's playing, where, the volume
              POST /mac/library  its movies and shows, for the phone to browse
              POST /mac/reply    the answer to a question the phone asked (/phone/ask)
              GET  /app/version, /app/download   its own updates (as relay.py serves them at home)
The phone:    GET  /phone/state  the Mac Pro's state, and whether it's there
              GET  /phone/library
              POST /phone/cmd    a command, or {"batch": [...]} several (the trackpad sends its moves this way)
              POST /phone/ask    a question for the Mac Pro (its episodes of a show): waits 15 s at most for the reply

Runs under Apple's /usr/bin/python3 (3.9), standard library only, as a LaunchAgent (relay/install.sh).
"""
import hmac
import http.server
import json
import os
import socketserver
import threading
import time
import uuid
from urllib.parse import urlparse, quote

PORT = 8792
KEYS = os.path.expanduser("~/Developer/macproshows-keys.txt")
LOG = os.path.expanduser("~/Library/Logs/macproshows-remote.log")
# The Mac Pro's app updates, as relay.py serves them on the home network (publish.sh puts them here): the same here,
# behind the key, so the Mac Pro updates from anywhere.
RELEASE = os.path.expanduser("~/Library/Application Support/macproshows-release")
WAIT = 25
ONLINE = 40  # the Mac Pro counts as there when it asked within this many seconds

# The iPhone app, to install from anywhere (remote-ios/build.sh makes it): a page with one button, at
# /install/<install.key>/ (its own key from the keys file, so the link never carries the remote's key).
IPA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "remote-ios", "build", "WoodruffRemote.ipa")
IPA_BUILD = os.path.join(os.path.dirname(IPA), "BUILD")

# The Mac Pro's library, kept on disk so a restart of this doesn't empty the phone's Watch page.
SAVED = os.path.expanduser("~/Library/Application Support/macproshows-remote/library.json")

cond = threading.Condition()
queue = []          # commands waiting for the Mac Pro
replies = {}        # reply id -> answer
state = {"value": {}, "library": {"movies": [], "shows": []}, "seen": 0.0, "asked": 0.0}


def load_library():
    try:
        with open(SAVED) as f:
            state["library"] = json.load(f)
    except (OSError, ValueError):
        pass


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
    try:
        for line in open(KEYS):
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
            build = open(IPA_BUILD).read().strip()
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

    def do_GET(self):
        if self.path.startswith("/install/"):
            return self.install(urlparse(self.path).path)
        if not self.allowed():
            return self.answer(403, {"error": "no"})
        path = urlparse(self.path).path
        if path == "/mac/wait":
            with cond:
                state["seen"] = time.time()
                if not queue:
                    cond.wait(WAIT)
                got = queue[:]
                del queue[:]
                state["seen"] = time.time()
            return self.answer(200, got)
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
        if path == "/phone/state":
            with cond:
                online = time.time() - state["seen"] < ONLINE
                return self.answer(200, {"online": online, "state": state["value"]})
        if path == "/phone/library":
            with cond:
                lib = state["library"]
                # None here yet: the Mac Pro is asked for it (once a minute at most).
                if not lib.get("movies") and not lib.get("shows") and time.time() - state["asked"] > 60:
                    state["asked"] = time.time()
                    queue.append({"op": "sendLibrary"})
                    cond.notify_all()
                return self.answer(200, lib)
        self.answer(404, {})

    def do_POST(self):
        if not self.allowed():
            return self.answer(403, {"error": "no"})
        path = urlparse(self.path).path
        b = self.body()
        if path == "/mac/state":
            with cond:
                state["value"] = b
                state["seen"] = time.time()
            return self.answer(200, {"ok": True})
        if path == "/mac/library":
            with cond:
                state["library"] = b
            save_library(b)
            log("library: %d movies, %d shows" % (len(b.get("movies", [])), len(b.get("shows", []))))
            return self.answer(200, {"ok": True})
        if path == "/mac/reply":
            with cond:
                replies[b.get("reply", "")] = b.get("data")
                cond.notify_all()
            return self.answer(200, {"ok": True})
        if path == "/phone/cmd":
            with cond:
                online = time.time() - state["seen"] < ONLINE
                queue.extend(b["batch"] if isinstance(b.get("batch"), list) else [b])
                del queue[:-500]  # never more than this waiting
                cond.notify_all()
            return self.answer(200, {"ok": True, "online": online})
        if path == "/phone/ask":
            rid = uuid.uuid4().hex
            b["reply"] = rid
            deadline = time.time() + 15
            with cond:
                queue.append(b)
                cond.notify_all()
                while rid not in replies and time.time() < deadline:
                    cond.wait(deadline - time.time())
                data = replies.pop(rid, None)
            if data is None:
                return self.answer(504, {"error": "The Mac Pro didn't answer."})
            return self.answer(200, data)
        self.answer(404, {})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    load_library()
    log("listening on 127.0.0.1:%d" % PORT)
    Server(("127.0.0.1", PORT), Handler).serve_forever()
