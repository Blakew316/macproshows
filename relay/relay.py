#!/usr/bin/python3
"""The Mac Studio's half of Shows: the films above 1080p that the Mac Pro can't play itself, or doesn't keep up with,
converted while they play, to the tallest picture the Mac Pro asks for (max=1080, 1440 or 2160; 1080 when it doesn't
say). The Mac Pro plays every film it can straight from Drive; what it finds, it tells here (/note, into the log).

The Mac Pro asks /start with the film's Drive id, where to start, and its Google sign-in (Authorization header).
This fetches the film from Drive, converts it with Apple's hardware video engine (ffmpeg, h264_videotoolbox: the
media engine does the work, not the processor) into HLS, and serves that at /s/<session>/index.m3u8. One film at a
time; one left alone ten minutes is stopped and its files removed. Answers the home network only.

Runs under Apple's /usr/bin/python3 (3.9), standard library only, as a LaunchAgent (relay/install.sh).
"""
import http.server
import json
import os
import shutil
import socketserver
import subprocess
import threading
import time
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

lock = threading.Lock()
sessions = {}  # id -> {"proc", "dir", "seen"}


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


def stop(sid):
    s = sessions.pop(sid, None)
    if not s:
        return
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
        url = "https://www.googleapis.com/drive/v3/files/%s?alt=media&supportsAllDrives=true" % file_id
        cmd = command(url, token, start_at, d, hardware=True, height=height)
        err = open(os.path.join(d, "ffmpeg.log"), "w")
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=err)
        sessions[sid] = {"proc": proc, "dir": d, "seen": time.time()}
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
                proc = subprocess.Popen(command(url, token, start_at, d, hardware=False, height=height), stdout=subprocess.DEVNULL, stderr=err)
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


def command(url, token, start_at, d, hardware, height=1080):
    """ffmpeg reading the film from Drive and writing HLS no taller than [height] into [d]. [hardware]: decoding and
    resizing on the video engine too (a 4K film then costs about half of one core while it converts, against three
    for the processor's resize)."""
    width, rate, most, buffered = SIZES[size(height)]
    head = [FFMPEG, "-hide_banner", "-loglevel", "error", "-nostdin"]
    if hardware:
        head += ["-hwaccel", "videotoolbox", "-hwaccel_output_format", "videotoolbox_vld"]
        scale = "scale_vt=w='min(%d,iw)':h=-2:color_matrix=bt709:color_primaries=bt709:color_transfer=bt709" % width
    else:
        scale = "scale='min(%d,iw)':-2:flags=bicubic,format=yuv420p" % width
    return head + [
        "-headers", "Authorization: Bearer %s\r\n" % token,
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

    def do_GET(self):
        if not home(self.client_address[0]):
            return self.answer(403, "{}")
        u = urlparse(self.path)
        if u.path == "/ping":
            return self.answer(200, json.dumps({"ok": True}))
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
            sid, why = start(file_id, start_at, auth[7:], height)
            if not sid:
                return self.answer(502, json.dumps({"error": why}))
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
