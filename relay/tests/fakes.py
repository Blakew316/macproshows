"""A pretend Mac Pro and a pretend phone for the meeting point's tests (test_remote.py).

Each talks to relay/remote.py over real sockets, the way the apps do: the Mac Pro reads /mac/stream a line at a
time and posts its state; the phone holds a WebSocket. The meeting point itself runs in the test's own process, on
a port of its own, with its files in a temporary folder (`Meeting`).
"""
import base64
import json
import os
import shutil
import socket
import struct
import sys
import tempfile
import threading
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import remote  # noqa: E402

KEY = "k" * 48


class Meeting:
    """The meeting point, started fresh: nothing queued, nobody seen, its key and files in a temporary folder."""

    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="meeting-")
        remote.KEYS = os.path.join(self.dir, "keys.txt")
        remote.LOG = os.path.join(self.dir, "remote.log")
        remote.SAVED = os.path.join(self.dir, "library.json")
        remote.SAVED_MAC = os.path.join(self.dir, "mac.json")
        with open(remote.KEYS, "w") as f:
            f.write("remote.key=%s\ninstall.key=abc\n" % KEY)
        with remote.cond:
            del remote.queue[:]
            remote.replies.clear()
            remote.state.update({"value": {}, "library": {"movies": [], "shows": []}, "seen": 0.0, "asked": 0.0,
                                 "version": 0, "lan": [], "told": ""})
            # The meeting point's state is the module's own, shared by every Meeting: a stream left open by the test
            # before would go on taking this one's commands. A newer stream number ends it, as a newer stream does.
            remote.state["stream"] += 1
            remote.cond.notify_all()
        self.server = remote.Server(("127.0.0.1", 0), remote.Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.port = self.server.server_address[1]

    def stop(self):
        self.server.shutdown()
        self.server.server_close()
        shutil.rmtree(self.dir, ignore_errors=True)

    def logged(self):
        """The lines the meeting point has written to its log so far."""
        try:
            with open(remote.LOG) as f:
                return f.read().splitlines()
        except OSError:
            return []

    def http(self, method, path, body=None, key=KEY):
        """One request; (status, headers, the JSON answer or None)."""
        s = socket.create_connection(("127.0.0.1", self.port), timeout=10)
        data = json.dumps(body).encode() if body is not None else b""
        req = "%s %s HTTP/1.1\r\nHost: x\r\nX-Remote-Key: %s\r\nConnection: close\r\n" % (method, path, key)
        if body is not None:
            req += "Content-Type: application/json\r\nContent-Length: %d\r\n" % len(data)
        s.sendall(req.encode() + b"\r\n" + data)
        buf = b""
        while True:
            d = s.recv(65536)
            if not d:
                break
            buf += d
        s.close()
        head, _, rest = buf.partition(b"\r\n\r\n")
        lines = head.decode().split("\r\n")
        headers = dict((k.lower(), v.strip()) for k, v in (line.split(":", 1) for line in lines[1:] if ":" in line))
        try:
            answer = json.loads(rest) if rest else None
        except ValueError:
            answer = None
        return int(lines[0].split()[1]), headers, answer


class FakeMac:
    """The Mac Pro's side: reads /mac/stream, keeping each command with the time it came; posts state when told to.

    `quiet()` stops it reading without closing anything, as a Mac that fell asleep or dropped off the network does.
    """

    def __init__(self, meeting):
        self.meeting = meeting
        self.s = socket.create_connection(("127.0.0.1", meeting.port), timeout=10)
        self.s.sendall(("GET /mac/stream HTTP/1.1\r\nHost: x\r\nX-Remote-Key: %s\r\n\r\n" % KEY).encode())
        self.got = []
        self.headers = {}
        self.ended = threading.Event()
        self.reading = True
        self.ready = threading.Event()
        threading.Thread(target=self._run, daemon=True).start()
        self.ready.wait(5)

    def state(self, **more):
        """Posts a state, as the app does (a current app says "proto": 2)."""
        return self.meeting.http("POST", "/mac/state", dict({"playing": False, "proto": 2}, **more))

    def quiet(self):
        self.reading = False

    def close(self):
        try:
            self.s.close()
        except OSError:
            pass

    def commands(self, wait=1.0, count=1):
        """The commands received so far, having waited up to [wait] seconds for [count] of them."""
        end = time.time() + wait
        while len(self.got) < count and time.time() < end:
            time.sleep(0.01)
        return [c for _, c in self.got]

    def _run(self):
        buf = b""
        body = False
        lines = b""
        self.s.settimeout(0.2)
        while True:
            if not self.reading:
                time.sleep(0.02)
                continue
            try:
                d = self.s.recv(65536)
            except socket.timeout:
                continue
            except OSError:
                break
            if not d:
                break
            now = time.time()
            buf += d
            if not body:
                if b"\r\n\r\n" not in buf:
                    continue
                head, buf = buf.split(b"\r\n\r\n", 1)
                for line in head.decode().split("\r\n")[1:]:
                    if ":" in line:
                        k, v = line.split(":", 1)
                        self.headers[k.lower()] = v.strip()
                body = True
                self.ready.set()
            while True:
                i = buf.find(b"\r\n")
                if i < 0:
                    break
                n = int(buf[:i], 16)
                if len(buf) < i + 2 + n + 2:
                    break
                lines += buf[i + 2:i + 2 + n]
                buf = buf[i + 2 + n + 2:]
            while b"\n" in lines:
                line, lines = lines.split(b"\n", 1)
                c = json.loads(line)
                if c:
                    self.got.append((now, c))
        self.ended.set()
        self.ready.set()


class FakePhone:
    """The phone's side: a WebSocket to /phone/ws; what the meeting point pushes is kept in `messages`."""

    def __init__(self, meeting):
        self.s = socket.create_connection(("127.0.0.1", meeting.port), timeout=10)
        k = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET /phone/ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nX-Remote-Key: %s\r\n\r\n" % (k, KEY)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            buf += self.s.recv(4096)
        self._rest = buf.split(b"\r\n\r\n", 1)[1]
        self.messages = []   # (when, decoded JSON)
        threading.Thread(target=self._run, daemon=True).start()

    def send(self, obj):
        data = json.dumps(obj).encode()
        mask = os.urandom(4)
        n = len(data)
        head = bytes([0x81]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n))
        self.s.sendall(head + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(data)))

    def close(self):
        try:
            self.s.close()
        except OSError:
            pass

    def states(self):
        """The messages that carried the Mac Pro's state."""
        return [m for _, m in self.messages if "state" in m]

    def beats(self):
        """Every message that says the line's alive (those with the state, and the short ones between)."""
        return [m for _, m in self.messages if "beat" in m]

    def wait_for(self, test, wait=2.0):
        """The first message [test] accepts, waiting up to [wait] seconds; None when none came."""
        end = time.time() + wait
        seen = 0
        while time.time() < end:
            for _, m in self.messages[seen:]:
                seen += 1
                if test(m):
                    return m
            time.sleep(0.01)
        return None

    def _run(self):
        buf = self._rest
        while True:
            while len(buf) >= 2:
                n = buf[1] & 0x7F
                off = 2
                if n == 126:
                    if len(buf) < 4:
                        break
                    n = struct.unpack(">H", buf[2:4])[0]
                    off = 4
                elif n == 127:
                    if len(buf) < 10:
                        break
                    n = struct.unpack(">Q", buf[2:10])[0]
                    off = 10
                if len(buf) < off + n:
                    break
                payload, buf = buf[off:off + n], buf[off + n:]
                try:
                    self.messages.append((time.time(), json.loads(payload)))
                except ValueError:
                    pass
            try:
                d = self.s.recv(65536)
            except OSError:
                return
            if not d:
                return
            buf += d
