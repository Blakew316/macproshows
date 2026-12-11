"""What relay/relay.py works out without a film or the network: the size it converts to, what it keeps of what the
Mac Pro's app tells it, and how it asks Google for a film (in bounded pieces, with a stand-in where Google is).

Run from the repository: python3 -m unittest discover -s relay/tests
"""
import http.client
import io
import json
import os
import shutil
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import relay  # noqa: E402


class Said(unittest.TestCase):
    def test_a_note_is_kept_as_one_plain_line(self):
        self.assertEqual(relay.said("build 77: playing Film straight from Drive: HEVC 2160p HDR"),
                         "build 77: playing Film straight from Drive: HEVC 2160p HDR")
        # A line break or a control character can't start a line of its own in the log.
        self.assertEqual(relay.said("one\ntwo\r\x00three\x1b[31m"), "one two  three [31m")
        self.assertEqual(relay.said("  \n "), "")
        self.assertEqual(relay.said(""), "")

    def test_a_note_is_no_longer_than_400_characters(self):
        self.assertEqual(len(relay.said("x" * 5000)), 400)

    def test_names_in_other_alphabets_are_kept(self):
        self.assertEqual(relay.said("Amélie, 千と千尋の神隠し"), "Amélie, 千と千尋の神隠し")

    def test_a_plus_in_a_films_name_stays_a_plus(self):
        # As the app sends it: spaces as %20, the plus as it is, "&" and "=" escaped.
        self.assertEqual(relay.noted("words=build%2079:%20playing%20Romeo%20+%20Juliet%20%26%20more%3D1"),
                         "build 79: playing Romeo + Juliet & more=1")
        self.assertEqual(relay.noted("words=Am%C3%A9lie"), "Amélie")
        self.assertEqual(relay.noted(""), "")
        self.assertEqual(relay.noted("other=1"), "")

    def test_the_log_takes_any_name_whatever_this_was_started_with(self):
        import tempfile
        was = relay.LOG
        with tempfile.TemporaryDirectory() as d:
            relay.LOG = os.path.join(d, "log")
            try:
                relay.log("Amélie, 千と千尋の神隠し, \udcff")
                with open(relay.LOG, encoding="utf-8") as f:
                    line = f.read()
            finally:
                relay.LOG = was
        self.assertIn("Amélie, 千と千尋の神隠し, ?", line)


class Size(unittest.TestCase):
    def test_the_tallest_listed_size_no_taller_than_asked(self):
        self.assertEqual(relay.size(2160), 2160)
        self.assertEqual(relay.size(1600), 1440)
        self.assertEqual(relay.size(1080), 1080)
        self.assertEqual(relay.size(5000), 2160)
        # Less than the smallest is the smallest.
        self.assertEqual(relay.size(720), 1080)


FILM = bytes(range(256)) * 2 + bytes(range(100))  # 612 bytes, no two stretches alike for long


class Drive:
    """Stands where Google is: a film in memory, what it was asked, and what it answers next ([script], one entry
    for each request in turn; None, or nothing left: the piece asked for).
    ("status", 403, "downloadQuotaExceeded"): a refusal; ("short", 3): the line drops after 3 bytes;
    ("offline",): it can't be reached; ("whole",): the whole film, the range ignored."""

    def __init__(self, script=None, film=FILM, before=None):
        self.film = film
        self.script = list(script or [])
        self.asked = []
        self.before = before

    def __call__(self, file_id, token, first, last):
        if self.before:
            self.before(len(self.asked))
        self.asked.append((first, last, token))
        act = self.script.pop(0) if self.script else None
        if act and act[0] == "offline":
            raise OSError("no route to Google")
        if act and act[0] == "status":
            body = {"error": {"code": act[1], "message": "no", "errors": [{"reason": act[2]}] if act[2] else []}}
            return act[1], {}, io.BytesIO(json.dumps(body).encode())
        if act and act[0] == "whole":
            return 200, {"Content-Type": "video/x-matroska"}, io.BytesIO(self.film)
        if first >= len(self.film):
            return 416, {"Content-Range": "bytes */%d" % len(self.film)}, io.BytesIO(b"")
        last = min(last, len(self.film) - 1)
        data = self.film[first:last + 1]
        if act and act[0] == "short":
            data = data[:act[1]]
        return 206, {"Content-Range": "bytes %d-%d/%d" % (first, last, len(self.film)),
                     "Content-Type": "video/x-matroska"}, io.BytesIO(data)

    def sizes(self):
        return [last - first + 1 for first, last, _ in self.asked]


class Out:
    """ffmpeg's line, as `feed` sees it ([leaves]: it goes once it has taken that many bytes)."""

    def __init__(self, leaves=None):
        self.heads = []
        self.data = bytearray()
        self.refused = []
        self.leaves = leaves

    def head(self, first, last, size, kind, ranged):
        self.heads.append((first, last, size, kind, ranged))
        return True

    def send(self, data):
        if self.leaves is not None and len(self.data) >= self.leaves:
            return False
        self.data += data
        return True

    def refuse(self, code):
        self.refused.append(code)


def session(token="t1"):
    return {"file": "film1", "token": token, "gone": False, "asks": 0, "asked": 0, "biggest": 0, "got": 0}


class Pieces(unittest.TestCase):
    """Google is asked for a film in bounded pieces, never "from here to the end" (what used a film's daily
    allowance up for the whole family)."""

    def setUp(self):
        self.was = (relay.FIRST, relay.MOST, relay.SIGN_IN, relay.LOG)
        self.dir = tempfile.mkdtemp(prefix="relay-")
        relay.FIRST, relay.MOST, relay.SIGN_IN, relay.LOG = 8, 64, 2, os.path.join(self.dir, "log")
        relay.stopped.clear()
        self.slept = []

    def tearDown(self):
        relay.FIRST, relay.MOST, relay.SIGN_IN, relay.LOG = self.was
        relay.stopped.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def sleep(self, seconds):
        self.slept.append(seconds)

    def feed(self, s, at, last, drive, out=None):
        out = out or Out()
        relay.feed(s, at, last, out, ask=drive, sleep=self.sleep)
        return out

    def test_the_pieces_double_up_to_the_most_and_no_further(self):
        drive, s = Drive(), session()
        out = self.feed(s, 0, None, drive)
        self.assertEqual(drive.sizes()[:5], [8, 16, 32, 64, 64])
        self.assertLessEqual(max(drive.sizes()), 64)
        self.assertEqual(bytes(out.data), FILM)
        # ffmpeg is told the whole of what it asked for, not the first piece.
        self.assertEqual(out.heads, [(0, 611, 612, "video/x-matroska", True)])
        self.assertEqual((s["asks"], s["biggest"], s["got"]), (len(drive.asked), 64, 612))
        self.assertEqual(s["asked"], sum(drive.sizes()))
        self.assertEqual(relay.stopped, {})

    def test_the_real_sizes(self):
        self.assertEqual(self.was[:2], (8 << 20, 64 << 20))
        relay.FIRST, relay.MOST = self.was[:2]
        self.assertEqual([relay.piece(n) for n in (0, 8 << 20, 16 << 20, 32 << 20, 64 << 20)],
                         [8 << 20, 16 << 20, 32 << 20, 64 << 20, 64 << 20])

    def test_no_more_than_ffmpeg_asked_for(self):
        drive = Drive()
        out = self.feed(session(), 10, 29, drive)
        self.assertEqual([(a, b) for a, b, _ in drive.asked], [(10, 17), (18, 29)])
        self.assertEqual(bytes(out.data), FILM[10:30])
        self.assertEqual(out.heads, [(10, 29, 612, "video/x-matroska", True)])

    def test_from_near_the_end_google_stops_at_the_end(self):
        drive = Drive()
        out = self.feed(session(), 608, None, drive)
        self.assertEqual([(a, b) for a, b, _ in drive.asked], [(608, 615)])
        self.assertEqual(bytes(out.data), FILM[608:])
        self.assertEqual(out.heads[0][:3], (608, 611, 612))

    def test_past_the_end_there_is_nothing(self):
        out = self.feed(session(), 700, None, Drive())
        self.assertEqual((out.refused, out.heads), ([416], []))
        self.assertEqual(relay.stopped, {})

    def test_a_sign_in_google_turns_down_is_replaced_by_the_mac_pros_new_one(self):
        s = session("old")
        drive = Drive([None, ("status", 401, "authError")])
        # (While it waits, the Mac Pro's new sign-in arrives: /token.)
        self.sleep = lambda seconds: s.update(token="new")
        out = self.feed(s, 0, None, drive)
        self.assertEqual(bytes(out.data), FILM)
        self.assertEqual([t for _, _, t in drive.asked][:3], ["old", "old", "new"])
        # The same piece again, not the film from its start.
        self.assertEqual(drive.asked[1][:2], drive.asked[2][:2])
        self.assertEqual(relay.stopped, {})

    def test_with_no_new_sign_in_it_stops_and_says_so(self):
        drive, s = Drive([("status", 401, "authError")]), session()
        out = self.feed(s, 0, None, drive)
        self.assertEqual((out.refused, len(drive.asked)), ([503], 1))
        self.assertEqual(relay.stopped["film1"]["word"], "refused")
        self.assertIn("Google answered 401 (authError)", relay.stopped["film1"]["said"])

    def test_the_daily_limit_stops_it_at_once_and_google_isnt_asked_again(self):
        drive = Drive([("status", 403, "downloadQuotaExceeded")])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual((out.refused, len(drive.asked), self.slept), ([503], 1, []))
        self.assertEqual((relay.stopped["film1"]["word"], relay.stopped["film1"]["said"]),
                         ("limit", "Google answered 403 (downloadQuotaExceeded)"))
        self.assertTrue(relay.held("film1"))
        # ffmpeg asks again (it does, at every place it jumps to): answered here, without Google.
        again = self.feed(session(), 100, None, drive)
        self.assertEqual((again.refused, len(drive.asked)), ([503], 1))
        with open(relay.LOG) as f:
            self.assertIn("Google stopped sending film1 at byte 0: Google answered 403 (downloadQuotaExceeded)", f.read())

    def test_the_limit_is_left_alone_only_for_a_few_minutes(self):
        relay.stopped["film1"] = {"word": "limit", "said": "x", "at": relay.time.time() - relay.HOLD - 1}
        self.assertFalse(relay.held("film1"))
        relay.stopped["film1"] = {"word": "busy", "said": "x", "at": relay.time.time()}
        self.assertFalse(relay.held("film1"))

    def test_the_limit_part_way_ends_the_film_there(self):
        drive = Drive([None, ("status", 403, "downloadQuotaExceeded")])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual((bytes(out.data), out.refused), (FILM[:8], []))
        self.assertEqual(relay.stopped["film1"]["word"], "limit")

    def test_google_too_busy_is_asked_again_shortly(self):
        drive = Drive([("status", 403, "userRateLimitExceeded"), ("status", 429, None), ("status", 503, None)])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual(bytes(out.data), FILM)
        self.assertEqual(sum(self.slept), 1 + 2 + 4)
        self.assertEqual(relay.stopped, {})

    def test_too_busy_for_half_a_minute_gives_up(self):
        drive = Drive([("status", 503, None)] * 9)
        out = self.feed(session(), 0, None, drive)
        self.assertEqual((out.refused, len(drive.asked), sum(self.slept)), ([503], 6, 31))
        self.assertEqual(relay.stopped["film1"]["word"], "busy")

    def test_a_line_that_drops_is_picked_up_where_it_stopped(self):
        drive = Drive([("short", 3), None, ("short", 5)])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual(bytes(out.data), FILM)
        self.assertEqual([(a, b) for a, b, _ in drive.asked][:2], [(0, 7), (3, 10)])
        self.assertLessEqual(max(drive.sizes()), 64)

    def test_after_a_drop_google_is_asked_as_at_a_new_place(self):
        # The pieces had grown to 32; asked for at that size again after every drop, a line that drops every few
        # megabytes names the biggest piece at each try.
        drive = Drive([None, None, ("short", 3), None, None])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual(bytes(out.data), FILM)
        self.assertEqual([(a, b) for a, b, _ in drive.asked][:5], [(0, 7), (8, 23), (24, 55), (27, 34), (35, 50)])

    def test_nothing_past_the_films_end_is_named_once_its_size_is_known(self):
        s = session()
        self.feed(s, 0, None, Drive(), Out(leaves=4))
        # ffmpeg looks at the film's last bytes: asked for as what is left, not a whole piece.
        drive = Drive()
        out = self.feed(s, len(FILM) - 5, None, drive)
        self.assertEqual(bytes(out.data), FILM[-5:])
        self.assertEqual([(a, b) for a, b, _ in drive.asked], [(len(FILM) - 5, len(FILM) - 1)])
        # Past its end: said without asking Google.
        drive = Drive()
        out = self.feed(s, len(FILM) + 10, None, drive)
        self.assertEqual((out.refused, drive.asked), ([416], []))

    def test_google_out_of_reach_is_tried_again(self):
        drive = Drive([("offline",), ("offline",)])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual(bytes(out.data), FILM)
        gone = Drive([("offline",)] * 9)
        out = self.feed(session(), 0, None, gone)
        self.assertEqual((out.refused, len(gone.asked)), ([503], 6))
        self.assertEqual(relay.stopped["film1"]["word"], "offline")

    def test_ffmpeg_gone_asks_for_nothing_more(self):
        drive = Drive()
        out = self.feed(session(), 0, None, drive, Out(leaves=8))
        # (The piece in hand when it went, and no other.)
        self.assertEqual((len(drive.asked), bytes(out.data)), (2, FILM[:8]))
        self.assertEqual(relay.stopped, {})

    def test_a_stopped_conversion_asks_for_nothing_more(self):
        s = session()
        drive = Drive(before=lambda n: s.update(gone=n >= 1))
        self.feed(s, 0, None, drive)
        self.assertEqual(len(drive.asked), 2)
        self.assertEqual(relay.stopped, {})

    def test_the_whole_film_in_one_answer_is_never_taken(self):
        drive = Drive([("whole",)])
        out = self.feed(session(), 0, None, drive)
        self.assertEqual((bytes(out.data), out.refused, len(drive.asked)), (b"", [503], 1))
        self.assertEqual(relay.stopped["film1"]["word"], "refused")

    def test_what_google_says(self):
        self.assertEqual(relay.reason(b'{"error": {"errors": [{"reason": "downloadQuotaExceeded"}], "code": 403}}'),
                         "downloadQuotaExceeded")
        for body in (b"", b"<html>", b"[]", b'{"error": "no"}', b'{"error": {"errors": []}}', b'{"error": {"errors": [3]}}'):
            self.assertIsNone(relay.reason(body))
        self.assertEqual(relay.step(206, None, False), "send")
        self.assertEqual(relay.step(401, "authError", False), "sign-in")
        self.assertEqual(relay.step(401, "authError", True), ("stop", "refused"))
        self.assertEqual(relay.step(403, "downloadQuotaExceeded", False), ("stop", "limit"))
        self.assertEqual(relay.step(403, "userRateLimitExceeded", False), "wait")
        self.assertEqual(relay.step(403, "rateLimitExceeded", True), "wait")
        self.assertEqual(relay.step(403, "forbidden", False), "sign-in")
        self.assertEqual(relay.step(403, None, True), ("stop", "refused"))
        self.assertEqual(relay.step(404, "notFound", False), ("stop", "gone"))
        self.assertEqual(relay.step(429, None, False), "wait")
        self.assertEqual(relay.step(500, None, False), "wait")
        self.assertEqual(relay.step(400, None, False), ("stop", "refused"))

    def test_ranges_are_read(self):
        self.assertEqual(relay.wanted(None), (0, None))
        self.assertEqual(relay.wanted("bytes=100-"), (100, None))
        self.assertEqual(relay.wanted("bytes=0-99"), (0, 99))
        for bad in ("bytes=-500", "bytes=9-3", "items=0-1", "bytes=0-1,5-9", "bytes=a-b"):
            self.assertIsNone(relay.wanted(bad))
        self.assertEqual(relay.sent("bytes 0-99/12345"), (0, 99, 12345))
        self.assertEqual(relay.sent("bytes 5-9/*"), (5, 9, None))
        for bad in (None, "", "bytes */100", "bytes 9-3/100", "0-9/100"):
            self.assertIsNone(relay.sent(bad))

    def test_sizes_are_said_plainly(self):
        self.assertEqual((relay.megabytes(56 << 20), relay.megabytes(3 << 30)), ("56 MB", "3.0 GB"))


class Command(unittest.TestCase):
    def test_ffmpeg_reads_from_here_and_carries_no_sign_in(self):
        for hardware in (True, False):
            cmd = relay.command("http://127.0.0.1:8790/film/abc123", 90, "/tmp/x", hardware, 2160)
            self.assertEqual(cmd[cmd.index("-i") + 1], "http://127.0.0.1:8790/film/abc123")
            self.assertNotIn("-headers", cmd)
            self.assertFalse([a for a in cmd if "Bearer" in a or "googleapis" in a])
            self.assertEqual(cmd[cmd.index("-ss") + 1], "90")


class Proc:
    """A conversion that's running, for a session nobody really started."""

    def poll(self):
        return None

    def terminate(self):
        pass

    def wait(self, timeout=None):
        return 0

    def kill(self):
        pass


class Lines(unittest.TestCase):
    """The converter's own lines, asked as ffmpeg and the Mac Pro ask them."""

    def setUp(self):
        self.was = (relay.FIRST, relay.MOST, relay.LOG, relay.ask, relay.start)
        self.dir = tempfile.mkdtemp(prefix="relay-")
        relay.FIRST, relay.MOST, relay.LOG = 8, 64, os.path.join(self.dir, "log")
        self.drive = Drive()
        relay.ask = self.drive
        relay.stopped.clear()
        relay.sessions.clear()
        self.s = session()
        self.s.update({"proc": Proc(), "dir": os.path.join(self.dir, "s"), "seen": relay.time.time()})
        relay.sessions["abc123"] = self.s
        self.server = relay.Server(("127.0.0.1", 0), relay.Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        relay.FIRST, relay.MOST, relay.LOG, relay.ask, relay.start = self.was
        relay.sessions.clear()
        relay.stopped.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def get(self, path, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=10)
        c.request("GET", path, headers=headers or {})
        r = c.getresponse()
        body = r.read()
        c.close()
        return r.status, dict(r.getheaders()), body

    def test_ffmpeg_gets_the_film_from_where_it_asks(self):
        status, headers, body = self.get("/film/abc123", {"Range": "bytes=5-"})
        self.assertEqual((status, headers["Content-Range"], headers["Content-Length"]), (206, "bytes 5-611/612", "607"))
        self.assertEqual(body, FILM[5:])
        self.assertLessEqual(max(self.drive.sizes()), 64)
        self.assertEqual(self.drive.asked[0], (5, 12, "t1"))
        status, headers, body = self.get("/film/abc123")
        self.assertEqual((status, body, "Content-Range" in headers), (200, FILM, False))

    def test_a_film_nobody_converts_isnt_there(self):
        self.assertEqual(self.get("/film/zzz")[0], 404)
        self.assertEqual(self.get("/film/abc123", {"Range": "bytes=-5"})[0], 416)
        self.assertEqual(self.drive.asked, [])

    def test_the_mac_pros_new_sign_in_is_used_for_the_next_piece(self):
        self.assertEqual(self.get("/token?id=film1")[0], 400)
        status, _, body = self.get("/token?id=film1", {"Authorization": "Bearer t2"})
        self.assertEqual((status, json.loads(body)), (200, {"taken": 1}))
        self.assertEqual(self.s["token"], "t2")
        self.assertEqual(json.loads(self.get("/token?id=other", {"Authorization": "Bearer t3"})[2]), {"taken": 0})
        self.assertEqual(self.s["token"], "t2")
        self.get("/film/abc123", {"Range": "bytes=0-3"})
        self.assertEqual(self.drive.asked, [(0, 3, "t2")])

    def test_why_a_conversion_stopped_is_told_as_google_said_it(self):
        self.assertEqual(json.loads(self.get("/why?id=film1")[2]), {})
        self.drive.script = [("status", 403, "downloadQuotaExceeded")]
        self.assertEqual(self.get("/film/abc123", {"Range": "bytes=0-"})[0], 503)
        self.assertEqual(json.loads(self.get("/why?id=film1")[2]),
                         {"word": "limit", "said": "Google answered 403 (downloadQuotaExceeded)"})

    def test_a_film_google_wont_send_today_isnt_started_again_for_a_few_minutes(self):
        def never(*a, **k):
            raise AssertionError("a conversion was started")
        relay.start = never
        relay.stopped["film1"] = {"word": "limit", "said": "Google answered 403 (downloadQuotaExceeded)", "at": relay.time.time()}
        status, _, body = self.get("/start?id=film1&from=0&max=2160", {"Authorization": "Bearer t1"})
        self.assertEqual((status, json.loads(body)),
                         (502, {"error": "Google answered 403 (downloadQuotaExceeded)", "word": "limit"}))

    def test_a_start_that_fails_says_what_google_said(self):
        def failing(file_id, start_at, token, height=1080):
            relay.stopped[file_id] = {"word": "gone", "said": "Google answered 404 (notFound)", "at": relay.time.time()}
            return None, "Server returned 404 Not Found"
        relay.start = failing
        status, _, body = self.get("/start?id=film1&from=0", {"Authorization": "Bearer t1"})
        self.assertEqual((status, json.loads(body)), (502, {"error": "Google answered 404 (notFound)", "word": "gone"}))
        relay.start = lambda file_id, start_at, token, height=1080: (None, "it took too long to start")
        relay.stopped.clear()
        self.assertEqual(json.loads(self.get("/start?id=film1", {"Authorization": "Bearer t1"})[2]),
                         {"error": "it took too long to start"})

    def test_what_was_asked_goes_in_the_log_when_the_conversion_stops(self):
        self.get("/film/abc123", {"Range": "bytes=0-"})
        with relay.lock:
            relay.stop("abc123")
        with open(relay.LOG) as f:
            said = f.read()
        self.assertIn("abc123: asked Google %d times for 0 MB in all (the most in one: 0 MB), and was sent 0 MB"
                      % len(self.drive.asked), said)
        self.assertTrue(self.s["gone"])


if __name__ == "__main__":
    unittest.main()
