#!/usr/bin/python3
"""The Mac Studio's half of Shows: films too big for the Mac Pro (above 1080p) converted to 1080p while they play.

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

lock = threading.Lock()
sessions = {}  # id -> {"proc", "dir", "seen"}


def log(words):
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + words + "\n")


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


def start(file_id, start_at, token):
    """Starts converting [file_id] from [start_at] seconds; the session's id once the first parts are ready."""
    with lock:
        for sid in list(sessions):
            stop(sid)
        sid = uuid.uuid4().hex[:12]
        d = os.path.join(ROOT, sid)
        os.makedirs(d)
        url = "https://www.googleapis.com/drive/v3/files/%s?alt=media&supportsAllDrives=true" % file_id
        cmd = command(url, token, start_at, d, hardware=True)
        err = open(os.path.join(d, "ffmpeg.log"), "w")
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=err)
        sessions[sid] = {"proc": proc, "dir": d, "seen": time.time()}
        log("started %s: %s from %.0f s" % (sid, file_id, start_at))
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
                proc = subprocess.Popen(command(url, token, start_at, d, hardware=False), stdout=subprocess.DEVNULL, stderr=err)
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


def command(url, token, start_at, d, hardware):
    """ffmpeg reading the film from Drive and writing 1080p HLS into [d]. [hardware]: decoding and resizing on the
    video engine too (a 4K film then costs about half of one core while it converts, against three for the
    processor's resize)."""
    head = [FFMPEG, "-hide_banner", "-loglevel", "error", "-nostdin"]
    if hardware:
        head += ["-hwaccel", "videotoolbox", "-hwaccel_output_format", "videotoolbox_vld"]
        scale = "scale_vt=w='min(1920,iw)':h=-2:color_matrix=bt709:color_primaries=bt709:color_transfer=bt709"
    else:
        scale = "scale='min(1920,iw)':-2:flags=bicubic,format=yuv420p"
    return head + [
        "-headers", "Authorization: Bearer %s\r\n" % token,
        "-ss", str(max(0.0, start_at)), "-i", url,
        "-map", "0:v:0", "-map", "0:a:0?",
        "-vf", scale,
        "-c:v", "h264_videotoolbox", "-b:v", "8M", "-maxrate", "10M", "-bufsize", "16M", "-profile:v", "high",
        "-c:a", "aac", "-ac", "2", "-b:a", "192k",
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
            sid, why = start(file_id, start_at, auth[7:])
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
