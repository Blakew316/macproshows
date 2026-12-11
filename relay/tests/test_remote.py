"""What the meeting point (relay/remote.py) must do for the phone and the Mac Pro, checked over real sockets.

Run from the repository: python3 -m unittest discover -s relay/tests
The times it waits (how long a silent Mac Pro still counts as there, how often the lines say they're alive) are
shortened here so the tests take seconds.
"""
import socket
import time
import unittest

from fakes import KEY, FakeMac, FakePhone, Meeting, remote


class MeetingCase(unittest.TestCase):
    def setUp(self):
        self.old = dict((k, getattr(remote, k)) for k in ("ONLINE", "ONLINE_OLD", "BEAT", "PHONE_BEAT") if hasattr(remote, k))
        remote.ONLINE = 0.6
        remote.ONLINE_OLD = 3.0
        remote.BEAT = 0.2
        remote.PHONE_BEAT = 0.2
        self.meeting = Meeting()
        self.open = []

    def tearDown(self):
        for x in self.open:
            x.close()
        self.meeting.stop()
        for k, v in self.old.items():
            setattr(remote, k, v)

    def mac(self):
        m = FakeMac(self.meeting)
        self.open.append(m)
        return m

    def phone(self):
        p = FakePhone(self.meeting)
        self.open.append(p)
        return p


class Liveness(MeetingCase):
    def test_a_mac_that_goes_silent_is_soon_reported_as_gone(self):
        mac = self.mac()
        mac.state()
        self.assertTrue(self.meeting.http("GET", "/phone/state")[2]["online"])
        mac.quiet()   # asleep: the connection stays open, nothing more comes from it
        time.sleep(1.2)
        self.assertFalse(self.meeting.http("GET", "/phone/state")[2]["online"])

    def test_a_command_for_a_mac_that_has_gone_is_answered_as_such(self):
        mac = self.mac()
        mac.state()
        mac.quiet()
        time.sleep(1.2)
        _, _, answer = self.meeting.http("POST", "/phone/cmd", {"op": "click"})
        self.assertFalse(answer["online"])

    def test_what_was_asked_of_a_dead_line_reaches_the_mac_when_it_is_back(self):
        mac = self.mac()
        mac.state()
        mac.quiet()
        time.sleep(1.2)
        self.meeting.http("POST", "/phone/cmd", {"op": "toggle"})
        time.sleep(0.5)   # the dead line must not take it
        back = self.mac()
        back.state()
        self.assertIn({"op": "toggle"}, back.commands(wait=2))

    def test_a_mac_that_keeps_posting_stays_online(self):
        mac = self.mac()
        for _ in range(8):
            mac.state()
            time.sleep(0.2)
        self.assertTrue(self.meeting.http("GET", "/phone/state")[2]["online"])

    def test_an_older_app_that_posts_rarely_still_counts_as_there(self):
        mac = self.mac()
        self.meeting.http("POST", "/mac/state", {"playing": False})   # no "proto": the app before this change
        time.sleep(1.2)
        self.assertTrue(self.meeting.http("GET", "/phone/state")[2]["online"])

    def test_the_log_says_when_a_silent_mac_is_back_and_how_long_it_was_gone(self):
        mac = self.mac()
        mac.state()
        mac.quiet()
        time.sleep(1.2)
        back = self.mac()
        back.state()
        back.state()
        lines = [line for line in self.meeting.logged() if "Mac Pro" in line]
        self.assertEqual(len(lines), 2, lines)   # once when it's first there, once when it's back: not for each state
        self.assertIn("the Mac Pro is here", lines[0])
        self.assertRegex(lines[1], r"the Mac Pro is back after 1(\.\d)? s of silence")

    def test_the_phone_is_told_at_once_when_the_mac_goes(self):
        mac = self.mac()
        mac.state()
        phone = self.phone()
        self.assertIsNotNone(phone.wait_for(lambda m: m.get("online") is True))
        mac.quiet()
        gone = phone.wait_for(lambda m: m.get("online") is False, wait=2.5)
        self.assertIsNotNone(gone)


class Lines(MeetingCase):
    def test_the_stream_says_how_often_it_beats(self):
        mac = self.mac()
        self.assertEqual(float(mac.headers["x-beat"]), remote.BEAT)

    def test_the_state_is_not_sent_to_the_phone_again_for_each_command(self):
        remote.ONLINE = 30   # (the Mac Pro stays there throughout: its coming and going isn't what's looked at)
        mac = self.mac()
        mac.state()
        phone = self.phone()
        phone.wait_for(lambda m: "state" in m)
        before = len(phone.states())
        for i in range(60):
            phone.send({"batch": [{"op": "move", "dx": 3, "dy": 1}]})
            time.sleep(0.005)
            if i % 20 == 19:
                mac.state()   # the Mac Pro saying it's still there: the same state again
        self.assertEqual(len(mac.commands(wait=1, count=60)), 60)
        time.sleep(0.2)
        self.assertEqual(len(phone.states()) - before, 0)

    def test_the_phone_hears_the_line_is_alive_when_nothing_changes(self):
        remote.ONLINE = 30
        mac = self.mac()
        mac.state()
        phone = self.phone()
        time.sleep(1.0)
        self.assertEqual(len(phone.states()), 1)        # the state once, when it connected
        self.assertGreaterEqual(len(phone.beats()), 4)  # then a short word every PHONE_BEAT (0.2 s here)
        self.assertEqual(phone.beats()[-1], {"online": True, "beat": remote.PHONE_BEAT})

    def test_a_changed_state_reaches_the_phone_at_once(self):
        mac = self.mac()
        mac.state()
        phone = self.phone()
        phone.wait_for(lambda m: "state" in m)
        sent = time.time()
        mac.state(locked=True)
        got = phone.wait_for(lambda m: m.get("state", {}).get("locked") is True, wait=1)
        self.assertIsNotNone(got)
        self.assertLess(time.time() - sent, 0.15)

    def test_commands_reach_the_mac_in_the_order_sent(self):
        mac = self.mac()
        mac.state()
        phone = self.phone()
        for i in range(40):
            phone.send({"op": "key", "key": "k%d" % i})
        self.assertEqual([c["key"] for c in mac.commands(wait=2, count=40)], ["k%d" % i for i in range(40)])

    def test_a_ping_comes_back_to_the_phone_that_sent_it(self):
        mac = self.mac()
        mac.state()
        asking, other = self.phone(), self.phone()
        asking.send({"op": "ping", "t": 4242})
        ping = [c for c in mac.commands(wait=2) if c.get("op") == "ping"][0]
        self.meeting.http("POST", "/mac/pong", ping)
        self.assertEqual(asking.wait_for(lambda m: "pong" in m, wait=1)["pong"], 4242)
        self.assertIsNone(other.wait_for(lambda m: "pong" in m, wait=0.3))

    def test_a_newer_stream_ends_the_older_one(self):
        first = self.mac()
        first.state()
        second = self.mac()
        self.assertTrue(first.ended.wait(2))
        self.meeting.http("POST", "/phone/cmd", {"op": "toggle"})
        self.assertIn({"op": "toggle"}, second.commands(wait=2))


class Queue(MeetingCase):
    def test_pointer_commands_for_an_absent_mac_are_not_kept_for_later(self):
        self.meeting.http("POST", "/phone/cmd", {"batch": [{"op": "move", "dx": 5, "dy": 5}, {"op": "click"}, {"op": "toggle"}]})
        mac = self.mac()
        mac.state()
        self.assertEqual(mac.commands(wait=1), [{"op": "toggle"}])

    def test_the_old_way_of_asking_still_works(self):
        self.meeting.http("POST", "/mac/state", {"playing": False})
        self.meeting.http("POST", "/phone/cmd", {"op": "toggle"})
        code, _, got = self.meeting.http("GET", "/mac/wait")
        self.assertEqual((code, got), (200, [{"op": "toggle"}]))

    def test_a_question_gets_the_macs_answer(self):
        mac = self.mac()
        mac.state()
        result = {}

        def ask():
            result["answer"] = self.meeting.http("POST", "/phone/ask", {"op": "episodes", "id": "show1"})

        import threading
        t = threading.Thread(target=ask)
        t.start()
        q = [c for c in mac.commands(wait=2) if c.get("op") == "episodes"][0]
        self.meeting.http("POST", "/mac/reply", {"reply": q["reply"], "data": [{"file": "f1"}]})
        t.join(5)
        self.assertEqual(result["answer"][2], [{"file": "f1"}])


class Record(MeetingCase):
    """What the log keeps for when the Mac Pro's screen shows nothing: nobody logs in to the Mac Pro to look."""

    def said(self):
        return [line.split(" ", 2)[2] for line in self.meeting.logged()
                if "the Mac Pro says" in line or "to the Mac Pro" in line or "asked of the Mac Pro" in line]

    def test_the_log_has_the_macs_own_word_of_its_display_once_for_each_change(self):
        mac = self.mac()
        mac.state(build=82, asleep=False, locked=False, screens=["SNY 1920\u00d71080 60 Hz"])
        mac.state(build=82, asleep=False, locked=False, screens=["SNY 1920\u00d71080 60 Hz"], pos=12)
        mac.state(build=82, asleep=True, locked=True, screens=[], womp=True)
        mac.state(build=82, asleep=True, locked=True, screens=[], womp=False)
        self.assertEqual(self.said(), ["the Mac Pro says: build 82, display lit, unlocked, sees SNY 1920\u00d71080 60 Hz",
                                       "the Mac Pro says: build 82, display dark, locked, sees no screen, wakes for the network",
                                       "the Mac Pro says: build 82, display dark, locked, sees no screen, doesn't wake for the network"])

    def test_an_older_app_that_says_nothing_of_its_screens_has_that_said(self):
        mac = self.mac()
        mac.state(build=60, asleep=False, locked=False)
        self.assertEqual(self.said(), ["the Mac Pro says: build 60, display lit, unlocked, doesn't say which screens it sees"])

    def test_what_a_screen_calls_itself_stays_on_one_line_of_the_log(self):
        mac = self.mac()
        mac.state(build=82, screens=["SNY\n2026-01-01 00:00:00 the Mac Pro is here", 7, "x" * 90])
        lines = self.meeting.logged()
        self.assertEqual(len([line for line in lines if "the Mac Pro says" in line]), 1, lines)
        self.assertEqual(len([line for line in lines if line.endswith("the Mac Pro is here")]), 1, lines)
        self.assertIn("x" * 40, lines[-1])
        self.assertNotIn("x" * 41, lines[-1])

    def test_the_log_says_a_display_command_was_asked_and_handed_on_by_name_only(self):
        mac = self.mac()
        mac.state()
        self.meeting.http("POST", "/phone/cmd", {"batch": [{"op": "displayWake"}, {"op": "move", "dx": 1, "dy": 1},
                                                           {"op": "unlock", "password": "hunter2"}]})
        self.assertEqual(len(mac.commands(wait=2, count=3)), 3)
        self.assertEqual(self.said(), ["asked of the Mac Pro: displayWake", "asked of the Mac Pro: unlock",
                                       "handed to the Mac Pro: displayWake", "handed to the Mac Pro: unlock"])
        text = "\n".join(self.meeting.logged())
        self.assertNotIn("hunter2", text)
        self.assertNotIn("move", text)

    def test_the_log_says_when_a_display_command_found_no_mac(self):
        self.meeting.http("POST", "/phone/cmd", {"op": "displayWake"})
        self.assertEqual(self.said(), ["asked of the Mac Pro: displayWake, which isn't there: not kept"])

    def test_the_log_says_when_a_display_command_waited_too_long_to_be_handed_on(self):
        remote.ONLINE = 30
        self.meeting.http("POST", "/mac/state", {"playing": False, "proto": 2})
        self.meeting.http("POST", "/phone/cmd", {"op": "displayWake"})
        time.sleep(2.7)
        mac = self.mac()
        self.assertEqual(mac.commands(wait=0.5), [])
        text = "\n".join(self.meeting.logged())
        self.assertRegex(text, r"too old to hand to the Mac Pro \(2\.\d s\): displayWake")
        self.assertNotIn("handed to the Mac Pro: displayWake", text)

    def test_a_command_with_no_name_to_speak_of_breaks_nothing(self):
        mac = self.mac()
        mac.state()
        self.meeting.http("POST", "/phone/cmd", {"batch": [{"op": ["wake"]}, {"op": None}, "wake", {"op": "toggle"}]})
        self.assertIn({"op": "toggle"}, mac.commands(wait=2, count=3))
        self.assertEqual(self.said(), [])


class Key(MeetingCase):
    def test_nothing_is_answered_without_the_key(self):
        for method, path in (("GET", "/phone/state"), ("GET", "/mac/stream"), ("POST", "/phone/cmd"), ("POST", "/mac/state"),
                             ("POST", "/phone/wake"), ("POST", "/mac/pong"), ("GET", "/phone/ws")):
            code, _, _ = self.meeting.http(method, path, {} if method == "POST" else None, key="wrong")
            self.assertEqual(code, 403, path)


class Wake(MeetingCase):
    def listen(self):
        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        u.bind(("127.0.0.1", 0))
        u.settimeout(2)
        self.addCleanup(u.close)
        return u

    def test_wake_sends_the_macs_magic_packet_to_its_network(self):
        u = self.listen()
        remote.WOL_PORT = u.getsockname()[1]
        mac = self.mac()
        mac.state(lan=[{"mac": "a8:20:66:01:02:03", "bcast": "127.0.0.1"}])
        code, _, answer = self.meeting.http("POST", "/phone/wake", {})
        self.assertEqual(code, 200)
        self.assertGreaterEqual(answer["sent"], 1)
        data, _ = u.recvfrom(1024)
        self.assertEqual(data, b"\xff" * 6 + bytes.fromhex("a82066010203") * 16)

    def test_wake_still_knows_the_mac_after_the_meeting_point_restarts(self):
        u = self.listen()
        remote.WOL_PORT = u.getsockname()[1]
        mac = self.mac()
        mac.state(lan=[{"mac": "a8:20:66:01:02:03", "bcast": "127.0.0.1"}])
        remote.state.update({"value": {}, "lan": []})   # as after a restart: only what was kept on disk
        remote.load_mac()
        self.meeting.http("POST", "/phone/wake", {})
        data, _ = u.recvfrom(1024)
        self.assertEqual(len(data), 102)

    def test_wake_says_so_when_it_never_met_the_mac(self):
        code, _, answer = self.meeting.http("POST", "/phone/wake", {})
        self.assertEqual((code, answer["sent"]), (200, 0))

    def test_wake_will_not_send_to_an_address_outside_the_home_network(self):
        mac = self.mac()
        mac.state(lan=[{"mac": "a8:20:66:01:02:03", "bcast": "8.8.8.8"}, {"mac": "not a mac", "bcast": "127.0.0.1"}])
        _, _, answer = self.meeting.http("POST", "/phone/wake", {})
        self.assertEqual(answer["sent"], 0)


if __name__ == "__main__":
    unittest.main()
