#!/usr/bin/python3
"""A stand-in for Google Drive, for Tests/door/run.sh.

It sends a film in ranges as Drive does, and writes down every request it is sent: what was asked for (a request
"from here to the end" is written as that, with how much it names), with which sign-in, what was answered and how
much was sent before the line closed. The test reads that file: it is the proof of what Google would have been asked.

    standin.py <port file> <log file> <id>=<film> [<id>=<film> ...]

Told what to do next at /control (the test's own line):
    phase=<name>   the name written on every request from now on
    dead=<n>       sign-ins "good-1" ... "good-<n>" are turned down (401), as one that has run out is
    drop=<bytes>   every answer's line is cut after this many bytes (0: never)
    limit=1        every request is answered 403 "downloadQuotaExceeded" (Drive's daily limit for a file)
    busy=<n>       the next n requests are answered 403 "userRateLimitExceeded"
    mbps=<n>       how fast it sends (0: as fast as it goes)
    lag=<ms>       how long before each answer begins (a line to Google across the internet; 0: at once)

Apple's /usr/bin/python3 (3.9), standard library only.
"""
import json
import os
import re
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn
from urllib.parse import parse_qs, urlparse

FILMS = {}
STATE = {"phase": "start", "dead": 0, "drop": 0, "limit": 0, "busy": 0, "mbps": 0, "lag": 0}
LOCK = threading.Lock()
LOG = None
COUNT = [0]


def note(entry):
    with LOCK:
        LOG.write(json.dumps(entry) + "\n")
        LOG.flush()


def refusal(status, reason, message):
    return json.dumps({"error": {"code": status, "message": message,
                                 "errors": [{"domain": "usageLimits" if status == 403 else "global",
                                             "reason": reason, "message": message}]}}).encode()


def span(header, size):
    """(first, last, open-ended) of a Range header in a file of [size] bytes; None when it can't be met."""
    if not header:
        return 0, size - 1, True
    m = re.match(r"^\s*bytes=(\d*)-(\d*)\s*$", header)
    if not m or (m.group(1) == "" and m.group(2) == ""):
        return None
    if m.group(1) == "":
        n = int(m.group(2))
        return (max(0, size - n), size - 1, False) if n > 0 else None
    first = int(m.group(1))
    if first >= size:
        return None
    if m.group(2) == "":
        return first, size - 1, True
    last = int(m.group(2))
    return (first, min(last, size - 1), False) if last >= first else None


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, status, body=b"", kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/control":
            q = parse_qs(url.query)
            with LOCK:
                for k, v in q.items():
                    if k == "phase":
                        STATE[k] = v[0]
                    elif k in STATE:
                        STATE[k] = int(v[0])
                said = dict(STATE)
            self.answer(200, json.dumps(said).encode())
            return
        m = re.match(r"^/film/([A-Za-z0-9_-]+)$", url.path)
        if not m or m.group(1) not in FILMS:
            self.answer(404, refusal(404, "notFound", "File not found."))
            return
        path = FILMS[m.group(1)]
        size = os.path.getsize(path)
        asked_range = self.headers.get("Range")
        token = (self.headers.get("Authorization") or "")
        token = token[7:] if token.startswith("Bearer ") else ""
        with LOCK:
            COUNT[0] += 1
            n = COUNT[0]
            phase, dead, drop, limit, mbps = STATE["phase"], STATE["dead"], STATE["drop"], STATE["limit"], STATE["mbps"]
            lag = STATE["lag"]
            busy = STATE["busy"] > 0
            good = re.match(r"^good-(\d+)$", token)
            signed = bool(good) and int(good.group(1)) > dead
            if signed and not limit and busy:
                STATE["busy"] -= 1
        s = span(asked_range, size)
        entry = {"n": n, "at": round(time.time(), 3), "phase": phase, "film": m.group(1), "range": asked_range,
                 "token": token, "takes": self.headers.get("Accept-Encoding") or ""}
        if s:
            entry.update({"first": s[0], "last": s[1], "open": s[2], "asked": s[1] - s[0] + 1})
        if lag:
            time.sleep(lag / 1000.0)
        if not signed:
            entry["status"] = 401
            note(entry)
            self.answer(401, refusal(401, "authError", "Invalid Credentials"))
            return
        if limit:
            entry["status"] = 403
            entry["reason"] = "downloadQuotaExceeded"
            note(entry)
            self.answer(403, refusal(403, "downloadQuotaExceeded", "The download quota for this file has been exceeded."))
            return
        if busy:
            entry["status"] = 403
            entry["reason"] = "userRateLimitExceeded"
            note(entry)
            self.answer(403, refusal(403, "userRateLimitExceeded", "User Rate Limit Exceeded."))
            return
        if not s:
            entry["status"] = 416
            note(entry)
            self.send_response(416)
            self.send_header("content-range", "bytes */%d" % size)
            self.send_header("content-length", "0")
            self.end_headers()
            return
        first, last, _ = s
        entry["status"] = 206 if asked_range else 200
        note(entry)
        self.send_response(entry["status"])
        # Names in small letters, as Google's own servers write them (they answer over HTTP/2).
        self.send_header("content-type", "video/mp4")
        self.send_header("accept-ranges", "bytes")
        if asked_range:
            self.send_header("content-range", "bytes %d-%d/%d" % (first, last, size))
        self.send_header("content-length", str(last - first + 1))
        self.end_headers()
        sent = 0
        cut = False
        if self.command != "HEAD":
            started = time.time()
            try:
                with open(path, "rb") as f:
                    f.seek(first)
                    left = last - first + 1
                    while left > 0:
                        want = min(65536, left)
                        if drop and sent + want > drop:
                            want = drop - sent
                        if want <= 0:
                            cut = True
                            break
                        data = f.read(want)
                        if not data:
                            break
                        self.wfile.write(data)
                        sent += len(data)
                        left -= len(data)
                        if mbps:
                            ahead = sent / (mbps * 125000.0) - (time.time() - started)
                            if ahead > 0:
                                time.sleep(ahead)
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, socket.timeout, OSError):
                pass
        note({"n": n, "done": True, "sent": sent, "cut": cut, "phase": phase})
        if cut or sent < last - first + 1:
            # The line dropped part-way: closed as it is, as a line to Drive that fails is.
            self.close_connection = True
            try:
                self.connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


class Server(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 64


def main(argv):
    global LOG
    if len(argv) < 4:
        print(__doc__)
        return 2
    for pair in argv[3:]:
        name, path = pair.split("=", 1)
        FILMS[name] = path
    LOG = open(argv[2], "w")
    server = Server(("127.0.0.1", 0), Handler)
    with open(argv[1] + ".tmp", "w") as f:
        f.write(str(server.server_address[1]))
    os.replace(argv[1] + ".tmp", argv[1])
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
