#!/usr/bin/python3
"""The Mac Studio's half of Shows: the films above 1080p that the Mac Pro can't play itself, or doesn't keep up with,
converted while they play, to the tallest picture the Mac Pro asks for (max=1080, 1440 or 2160; 1080 when it doesn't
say). The Mac Pro plays every film it can straight from Drive; what it finds, it tells here (/note, into the log).

The Mac Pro asks /start with the film's Drive id, where to start, and its Google sign-in (Authorization header).
This fetches the film from Drive, converts it with Apple's hardware video engine (ffmpeg, h264_videotoolbox: the
media engine does the work, not the processor) into HLS, and serves that at /s/<session>/index.m3u8. One film at a
time; one left alone ten minutes is stopped and its files removed. Answers the home network only.

ffmpeg never asks Google itself. It asked for a film as "everything from this byte on" at every start and at every
place it jumped to in the file, and Google counts a film's daily download allowance by what a request names: a few
of those on a 50-80 GB film used the allowance up for the whole family (Drive then answers 403
"downloadQuotaExceeded" to every device, for up to a day). So ffmpeg reads the film from this program (/film/<session>,
this Mac only), and this asks Google in bounded pieces: 8 MB at a new place, then twice as much each time the read
carries straight on, up to 64 MB, the next only when ffmpeg has taken the last (`feed`). The Google TVs and the Mac
Pro's own player ask the same way. The Mac Pro sends a new sign-in for the film as it plays (/token), Google's word
for a refusal is kept for it (/why), and how much was asked is written in the log when the conversion stops.

Runs under Apple's /usr/bin/python3 (3.9), standard library only, as a LaunchAgent (relay/install.sh).
"""
import http.client
import http.server
import json
import os
import re
import shutil
import socketserver
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from urllib.parse import urlparse, parse_qs

PORT = 8790
ROOT = os.path.expanduser("~/Library/Caches/macproshows-relay")
FFMPEG = next((p for p in ("/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg") if os.path.exists(p)), "ffmpeg")
IDLE = 600
LOG = os.path.expanduser("~/Library/Logs/macproshows-relay.log")
# The newest build of the Mac Pro's app, put here by the Mac Studio's build (macproshows-build.sh): version.json and
# app.zip. The app looks at /app/version and downloads /app/download to update itself.
RELEASE = os.path.expanduser("~/Library/Application Support/macproshows-release")

# The picture's height asked for -> its width, and the video's usual, most and buffered bit rates. (1080p was 8M:
# soft in dark scenes and fast ones.)
SIZES = {1080: (1920, "16M", "20M", "32M"), 1440: (2560, "26M", "32M", "52M"), 2160: (3840, "45M", "55M", "90M")}
# This file as it was when this started: changed since (a newer one pulled), it stops once nobody is watching, and
# launchd starts the new one.
ME = os.path.abspath(__file__)
MINE = os.path.getmtime(ME)

# Where a film's bytes are asked for.
DRIVE = "https://www.googleapis.com/drive/v3/files/%s?alt=media&supportsAllDrives=true"
# The pieces Google is asked for: the first at a new place, and the most in one (the Google TVs' sizes).
FIRST = 8 << 20
MOST = 64 << 20
# Seconds before each further try of a piece Google was too busy for, or couldn't be reached for.
WAITS = (1, 2, 4, 8, 16)
# How long a new sign-in from the Mac Pro is waited for when Google turns the one here down.
SIGN_IN = 25
# How long a film Google won't send today is left alone before Google is asked again.
HOLD = 300

lock = threading.Lock()
sessions = {}  # id -> {"proc", "dir", "seen", "file", "token", "gone", "asks", "asked", "biggest", "got"}
stopped = {}  # a film's Drive id -> {"word", "said", "at"}: why Google stopped sending it, as it said it


def size(asked):
    """The size to convert to for [asked] (the height the Mac Pro wants): the tallest listed that's no taller."""
    return max([h for h in SIZES if h <= asked] or [1080])


def log(words):
    # Always UTF-8, whatever this was started with: a film's name in another alphabet is kept, never an error.
    with open(LOG, "a", encoding="utf-8", errors="replace") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + words + "\n")


def said(words):
    """What the Mac Pro's app tells of itself (/note), fit for one line of the log: nothing that isn't printable,
    and no more than 400 characters."""
    return "".join(c if c.isprintable() else " " for c in words)[:400].strip()


def noted(query):
    """The words of a /note, from its query. The app writes a space as %20 and leaves a plus as it is, so a plus
    here is a plus (a film's name can have one), not the space a web form would mean by it."""
    return said((parse_qs(query.replace("+", "%2B")).get("words") or [""])[0])


def megabytes(n):
    mb = n / 1048576.0
    return "%.1f GB" % (mb / 1024) if mb >= 1024 else "%.0f MB" % mb


def piece(previous):
    """The size of the piece after one of [previous] bytes (0: the first at a new place)."""
    return FIRST if previous <= 0 else min(previous * 2, MOST)


def wanted(header):
    """A Range as ffmpeg sends it ("bytes=100-", "bytes=0-99"; none: the whole film): (first, last), last None for
    "to the end". None when it can't be read."""
    if not header:
        return 0, None
    m = re.match(r"^\s*bytes=(\d+)-(\d*)\s*$", header)
    if not m:
        return None
    first = int(m.group(1))
    last = int(m.group(2)) if m.group(2) else None
    return None if last is not None and last < first else (first, last)


def sent(header):
    """Google's Content-Range ("bytes 0-99/12345"): (first, last, the whole film's size, None for "*")."""
    m = re.match(r"^\s*bytes\s+(\d+)-(\d+)/(\d+|\*)\s*$", header or "")
    if not m or int(m.group(2)) < int(m.group(1)):
        return None
    return int(m.group(1)), int(m.group(2)), None if m.group(3) == "*" else int(m.group(3))


def reason(body):
    """Google's own word for a refusal, from its answer ("downloadQuotaExceeded", "userRateLimitExceeded")."""
    try:
        errors = (json.loads(body.decode("utf-8", "replace")).get("error") or {}).get("errors") or []
        return errors[0].get("reason") or None
    except (ValueError, AttributeError, IndexError, TypeError):
        return None


def step(status, why, again):
    """What to do with Google's answer to a piece: "send" it on, ask with a new "sign-in" (a 401; or a 403 that
    isn't one of Google's limits), "wait" and ask again (busy, or limiting how fast it's asked), or stop:
    ("stop", "limit" | "refused" | "gone"). [again]: a new sign-in has been tried for this piece already."""
    r = (why or "").lower()
    if status in (200, 206):
        return "send"
    if status == 401:
        return ("stop", "refused") if again else "sign-in"
    if status == 403:
        if r == "downloadquotaexceeded":
            return ("stop", "limit")
        if "ratelimit" in r:
            return "wait"
        return ("stop", "refused") if again else "sign-in"
    if status in (404, 410):
        return ("stop", "gone")
    if status == 429 or 500 <= status <= 599:
        return "wait"
    return ("stop", "refused")


def ask(file_id, token, first, last):
    """Google's answer to bytes [first]...[last] of a film: its status, its headers, and its body to read from.
    OSError when Google couldn't be reached."""
    # (The film as it is, never packed: a server that packs a file counts the range in the packed copy.)
    request = urllib.request.Request(DRIVE % file_id, headers={"Authorization": "Bearer " + token,
                                                               "Range": "bytes=%d-%d" % (first, last),
                                                               "Accept-Encoding": "identity"})
    try:
        answer = urllib.request.urlopen(request, timeout=30)
        return answer.status, answer.headers, answer
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e


def held(file_id):
    """Whether Google said within the last few minutes that it won't send [file_id] today."""
    why = stopped.get(file_id)
    return bool(why) and why["word"] == "limit" and time.time() - why["at"] < HOLD


def feed(s, at, last, out, ranged=True, ask=None, sleep=time.sleep):
    """Bytes [at]...[last] (None: to its end) of the film session [s] converts, to ffmpeg ([out]), asked of Google
    in bounded pieces: the next only when ffmpeg has taken the last. Each goes with the sign-in the session has
    then; one whose line drops is asked for again from where it stopped; Google's word for a refusal is kept
    (`stopped`), and the film isn't asked for again and again. [out]: head(first, last, size, kind, ranged), which
    starts the answer, send(data) and refuse(code); the first two are False once ffmpeg has gone."""
    ask = ask or globals()["ask"]
    previous = 0
    head = False
    again = False
    tries = 0

    def later():
        """Waits before another try; False when there are no more, or the conversion has been stopped."""
        if tries > len(WAITS):
            return False
        waited = 0.0
        while waited < WAITS[tries - 1] and not s.get("gone"):
            sleep(0.5)
            waited += 0.5
        return not s.get("gone")

    def give_up(word, said):
        if not s.get("gone"):
            stopped[s["file"]] = {"word": word, "said": said, "at": time.time()}
            log("Google stopped sending %s at byte %d: %s" % (s["file"], at, said))
        if not head:
            out.refuse(404 if word == "gone" else 503)

    # The film's size, once an earlier answer has said it: nothing past its end is named. (ffmpeg looks at a
    # film's last bytes for its index; that was asked for as 8 MB where a few thousand bytes were left.)
    whole = s.get("size")
    if whole:
        if at >= whole:
            out.refuse(416)
            return
        last = whole - 1 if last is None else min(last, whole - 1)

    while (last is None or at <= last) and not s.get("gone"):
        if held(s["file"]):
            if not head:
                out.refuse(503)
            return
        size = piece(previous)
        end = at + size - 1 if last is None else min(at + size - 1, last)
        token = s["token"]
        s["asks"] += 1
        s["asked"] += end - at + 1
        s["biggest"] = max(s["biggest"], end - at + 1)
        try:
            status, headers, body = ask(s["file"], token, at, end)
        except (OSError, http.client.HTTPException) as e:
            tries += 1
            if later():
                continue
            return give_up("offline", "Google couldn't be reached (%s)" % e)
        if status not in (200, 206):
            try:
                why = reason(body.read(16384))
            except (OSError, http.client.HTTPException):
                why = None
            body.close()
            said = "Google answered %d%s" % (status, " (%s)" % why if why else "")
            if status == 416:
                # Past the film's end: nothing is there.
                if not head:
                    out.refuse(416)
                return
            what = step(status, why, again)
            if what == "sign-in":
                # The Mac Pro sends a new one every few minutes (/token): waited for, a little.
                again = True
                waited = 0.0
                while s["token"] == token and waited < SIGN_IN and not s.get("gone"):
                    sleep(0.5)
                    waited += 0.5
                if s["token"] != token:
                    continue
                return give_up("refused", said + ", and the Mac Pro sent no new sign-in")
            if what == "wait":
                tries += 1
                if later():
                    continue
                return give_up("busy", said)
            return give_up(what[1], said)
        got = sent(headers.get("Content-Range")) if status == 206 else None
        if not got or got[0] != at:
            # The whole film in one answer, or another part of it: never taken (the first is what this is here to
            # stop).
            body.close()
            return give_up("refused", "Google sent something other than the piece asked for")
        end = min(end, got[1])
        if got[2] is not None:
            s["size"] = got[2]
            last = got[2] - 1 if last is None else min(last, got[2] - 1)
        elif got[1] < at + size - 1 and last is None:
            last = got[1]
        if last is None:
            last = got[1]
        if not head:
            head = True
            if not out.head(at, last, got[2], headers.get("Content-Type") or "application/octet-stream", ranged):
                body.close()
                return
        again = False
        want = end - at + 1
        came = 0
        while came < want:
            try:
                data = body.read(min(262144, want - came))
            except (OSError, http.client.HTTPException):
                data = b""
            if not data:
                break
            if not out.send(data):
                body.close()
                return
            came += len(data)
            s["got"] += len(data)
        body.close()
        at += came
        if came < want:
            # Google's line dropped part-way: on from where it stopped, asked for as at a new place (8 MB, then
            # twice as much each time one comes whole). Asked for at the size it had reached, a line that dropped
            # every few megabytes named 64 MB at every try.
            previous = 0
            tries = 1 if came else tries + 1
            if later():
                continue
            return give_up("offline", "Google's line kept dropping")
        previous = size
        tries = 0


def stop(sid):
    s = sessions.pop(sid, None)
    if not s:
        return
    s["gone"] = True
    if s.get("asks"):
        log("%s: asked Google %d times for %s in all (the most in one: %s), and was sent %s"
            % (sid, s["asks"], megabytes(s["asked"]), megabytes(s["biggest"]), megabytes(s["got"])))
    if s["proc"].poll() is None:
        s["proc"].terminate()
        try:
            s["proc"].wait(5)
        except subprocess.TimeoutExpired:
            s["proc"].kill()
    shutil.rmtree(s["dir"], ignore_errors=True)


def sweeper():
    while True:
        time.sleep(30)
        with lock:
            for sid in [k for k, s in sessions.items() if time.time() - s["seen"] > IDLE]:
                log("stopped %s (nobody watching)" % sid)
                stop(sid)
            if sessions:
                continue
            # Nobody is watching, and no film can start while this is held. (Looked at after it was let go, a film
            # asked for in that moment started converting under a converter about to stop.)
            try:
                newer = os.path.getmtime(ME) != MINE
            except OSError:
                newer = False
            if newer:
                log("a newer relay.py is here: stopping, to start as it")
                os._exit(0)


def start(file_id, start_at, token, height=1080):
    """Starts converting [file_id] from [start_at] seconds, to a picture no taller than [height]; the session's id
    once the first parts are ready."""
    with lock:
        for sid in list(sessions):
            stop(sid)
        sid = uuid.uuid4().hex[:12]
        d = os.path.join(ROOT, sid)
        os.makedirs(d)
        # Asked for afresh: what Google said of it before is forgotten.
        stopped.pop(file_id, None)
        # ffmpeg reads the film from here (/film/<session>), never from Google itself.
        url = "http://127.0.0.1:%d/film/%s" % (PORT, sid)
        s = {"dir": d, "seen": time.time(), "file": file_id, "token": token, "gone": False,
             "asks": 0, "asked": 0, "biggest": 0, "got": 0}
        sessions[sid] = s
        cmd = command(url, start_at, d, hardware=True, height=height)
        err = open(os.path.join(d, "ffmpeg.log"), "w")
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=err)
        s["proc"] = proc
        log("started %s: %s from %.0f s at up to %dp" % (sid, file_id, start_at, height))
    # Ready once two parts are listed (about twelve seconds of film).
    playlist = os.path.join(d, "index.m3u8")
    hardware = True
    for _ in range(150):
        time.sleep(0.5)
        if proc.poll() is not None and not os.path.exists(playlist) and hardware:
            # The video engine couldn't decode it: the processor does that part instead.
            hardware = False
            log("%s: the video engine couldn't take it; converting on the processor" % sid)
            with lock:
                if sid not in sessions:
                    return None, "stopped"
                err = open(os.path.join(d, "ffmpeg.log"), "w")
                proc = subprocess.Popen(command(url, start_at, d, hardware=False, height=height), stdout=subprocess.DEVNULL, stderr=err)
                sessions[sid]["proc"] = proc
            continue
        if proc.poll() is not None and not os.path.exists(playlist):
            with open(os.path.join(d, "ffmpeg.log")) as f:
                why = f.read().strip().splitlines()[-1:] or ["it stopped"]
            log("failed %s: %s" % (sid, why[0]))
            with lock:
                stop(sid)
            return None, why[0]
        if os.path.exists(playlist):
            with open(playlist) as f:
                if f.read().count("#EXTINF") >= 2:
                    return sid, None
    with lock:
        stop(sid)
    return None, "it took too long to start"


def command(url, start_at, d, hardware, height=1080):
    """ffmpeg reading the film from [url] (this program's /film/<session>: it carries no sign-in, and ffmpeg never
    asks Google itself) and writing HLS no taller than [height] into [d]. [hardware]: decoding and resizing on the
    video engine too (a 4K film then costs about half of one core while it converts, against three for the
    processor's resize)."""
    width, rate, most, buffered = SIZES[size(height)]
    head = [FFMPEG, "-hide_banner", "-loglevel", "error", "-nostdin"]
    if hardware:
        head += ["-hwaccel", "videotoolbox", "-hwaccel_output_format", "videotoolbox_vld"]
        scale = "scale_vt=w='min(%d,iw)':h=-2:color_matrix=bt709:color_primaries=bt709:color_transfer=bt709" % width
    else:
        scale = "scale='min(%d,iw)':-2:flags=bicubic,format=yuv420p" % width
    return head + [
        "-ss", str(max(0.0, start_at)), "-i", url,
        "-map", "0:v:0", "-map", "0:a:0?",
        "-vf", scale,
        "-c:v", "h264_videotoolbox", "-b:v", rate, "-maxrate", most, "-bufsize", buffered, "-profile:v", "high",
        "-c:a", "aac", "-ac", "2", "-b:a", "256k",
        "-f", "hls", "-hls_time", "6", "-hls_list_size", "0", "-hls_playlist_type", "event",
        "-hls_segment_filename", os.path.join(d, "part%05d.ts"), os.path.join(d, "index.m3u8")]


def home(addr):
    if addr.startswith(("127.", "192.168.", "10.", "100.")):
        return True
    p = addr.split(".")
    return len(p) == 4 and p[0] == "172" and p[1].isdigit() and 16 <= int(p[1]) <= 31


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def answer(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    # ffmpeg's line, for `feed`.
    def head(self, first, last, size, kind, ranged):
        try:
            self.send_response(206 if ranged else 200)
            self.send_header("Content-Type", kind)
            self.send_header("Accept-Ranges", "bytes")
            if ranged:
                self.send_header("Content-Range", "bytes %d-%d/%s" % (first, last, "*" if size is None else size))
            self.send_header("Content-Length", str(last - first + 1))
            self.end_headers()
            return True
        except OSError:
            return False

    def send(self, data):
        try:
            self.wfile.write(data)
            return True
        except OSError:
            return False

    def refuse(self, code):
        try:
            self.answer(code, "{}")
        except OSError:
            pass

    def film(self, sid):
        """The film a session converts, for its ffmpeg: this Mac only."""
        if not self.client_address[0].startswith("127."):
            return self.answer(403, "{}")
        with lock:
            s = sessions.get(sid)
        want = wanted(self.headers.get("Range"))
        if not s:
            return self.answer(404, "{}")
        if want is None:
            return self.answer(416, "{}")
        feed(s, want[0], want[1], self, ranged=bool(self.headers.get("Range")))

    def do_GET(self):
        if not home(self.client_address[0]):
            return self.answer(403, "{}")
        u = urlparse(self.path)
        if u.path == "/ping":
            return self.answer(200, json.dumps({"ok": True}))
        if u.path.startswith("/film/"):
            return self.film(u.path[6:])
        if u.path in ("/token", "/why"):
            file_id = (parse_qs(u.query).get("id") or [""])[0]
            if u.path == "/why":
                # Why the conversion of a film stopped, when Google stopped sending it: its word, as it said it.
                why = stopped.get(file_id)
                return self.answer(200, json.dumps({"word": why["word"], "said": why["said"]} if why else {}))
            # A new sign-in from the Mac Pro for the film being converted: the next piece is asked for with it.
            auth = self.headers.get("Authorization", "")
            if not auth.startswith("Bearer ") or not auth[7:].strip():
                return self.answer(400, "{}")
            taken = 0
            with lock:
                for s in sessions.values():
                    if s["file"] == file_id:
                        s["token"] = auth[7:].strip()
                        taken += 1
            return self.answer(200, json.dumps({"taken": taken}))
        if u.path == "/note":
            # How films play on the Mac Pro, told by its app (Studio.tell), kept here where the app is built.
            words = noted(u.query)
            if words:
                log("%s says: %s" % (self.client_address[0], words))
            return self.answer(200, "{}")
        if u.path in ("/app/version", "/app/download"):
            log("%s asked for %s" % (self.client_address[0], u.path))
            name = "version.json" if u.path.endswith("version") else "app.zip"
            path = os.path.join(RELEASE, name)
            if not os.path.exists(path):
                return self.answer(404, "{}")
            with open(path, "rb") as f:
                data = f.read()
            return self.answer(200, data, "application/json" if name.endswith("json") else "application/zip")
        if u.path == "/start":
            q = parse_qs(u.query)
            auth = self.headers.get("Authorization", "")
            file_id = (q.get("id") or [""])[0]
            if not auth.startswith("Bearer ") or not file_id.replace("-", "").replace("_", "").isalnum():
                return self.answer(400, json.dumps({"error": "bad request"}))
            try:
                start_at = float((q.get("from") or ["0"])[0])
            except ValueError:
                start_at = 0.0
            try:
                height = size(int((q.get("max") or ["1080"])[0]))
            except ValueError:
                height = 1080
            if held(file_id):
                # Google said minutes ago that it won't send this film today: it isn't asked again yet.
                return self.answer(502, json.dumps({"error": stopped[file_id]["said"], "word": "limit"}))
            sid, why = start(file_id, start_at, auth[7:], height)
            if not sid:
                # What Google said, when that's why (ffmpeg only knows that its film didn't come).
                google = stopped.get(file_id)
                return self.answer(502, json.dumps({"error": google["said"], "word": google["word"]} if google else {"error": why}))
            return self.answer(200, json.dumps({"session": sid, "playlist": "/s/%s/index.m3u8" % sid}))
        parts = u.path.strip("/").split("/")
        if len(parts) == 3 and parts[0] == "s":
            sid, name = parts[1], parts[2]
            with lock:
                s = sessions.get(sid)
                if s:
                    s["seen"] = time.time()
            if not s or "/" in name or not (name.endswith(".m3u8") or name.endswith(".ts")):
                return self.answer(404, "{}")
            path = os.path.join(s["dir"], name)
            if not os.path.exists(path):
                return self.answer(404, "{}")
            with open(path, "rb") as f:
                data = f.read()
            kind = "application/vnd.apple.mpegurl" if name.endswith(".m3u8") else "video/mp2t"
            return self.answer(200, data, kind)
        self.answer(404, "{}")


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    shutil.rmtree(ROOT, ignore_errors=True)
    os.makedirs(ROOT, exist_ok=True)
    threading.Thread(target=sweeper, daemon=True).start()
    log("listening on %d" % PORT)
    Server(("0.0.0.0", PORT), Handler).serve_forever()
