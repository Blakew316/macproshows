"""What relay/renew.py must decide: when the Mac Studio's converter is started again as a newer relay.py, and when
it's left alone. Nothing here asks launchd or ps anything: what they'd say is handed in.

Run from the repository: python3 -m unittest discover -s relay/tests
"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import renew  # noqa: E402

LISTED = """{
\t"LimitLoadToSessionType" = "Aqua";
\t"Label" = "com.blakew316.macproshows.relay";
\t"OnDemand" = false;
\t"LastExitStatus" = 0;
\t"PID" = 4312;
\t"Program" = "/usr/bin/python3";
};
"""

PRINTED = """gui/501/com.blakew316.macproshows.relay = {
\tactive count = 1
\tpath = /Users/someone/Library/LaunchAgents/com.blakew316.macproshows.relay.plist
\tstate = running

\tprogram = /usr/bin/python3
\tpid = 977
\timmediate reason = speculative
}
"""


class Reading(unittest.TestCase):
    def test_the_process_id_launchctl_lists(self):
        self.assertEqual(renew.pid_in(LISTED), 4312)

    def test_the_process_id_launchctl_prints(self):
        self.assertEqual(renew.pid_in(PRINTED), 977)

    def test_a_job_that_is_not_running_has_none(self):
        self.assertIsNone(renew.pid_in(LISTED.replace('\t"PID" = 4312;\n', "")))
        self.assertIsNone(renew.pid_in(""))
        self.assertIsNone(renew.pid_in(None))

    def test_how_long_a_process_has_run(self):
        self.assertEqual(renew.seconds_in("00:07"), 7)
        self.assertEqual(renew.seconds_in("  12:34\n"), 12 * 60 + 34)
        self.assertEqual(renew.seconds_in("01:02:03"), 3723)
        self.assertEqual(renew.seconds_in("3-04:05:06"), ((3 * 24 + 4) * 60 + 5) * 60 + 6)

    def test_what_is_not_a_time_is_none(self):
        for words in ("", None, "ELAPSED", "1:2:3:4", "-01:02"):
            self.assertIsNone(renew.seconds_in(words), words)


PROCESSES = """    1 Ss
    1 S
 4312 S
 4312 Z
  977 Z
  977 Z+
   55 R+
"""


class Deciding(unittest.TestCase):
    def test_a_child_still_running_is_a_film_being_converted(self):
        self.assertTrue(renew.converting(PROCESSES, 4312))

    def test_children_that_have_ended_do_not_count(self):
        self.assertFalse(renew.converting(PROCESSES, 977))

    def test_no_children_is_no_film(self):
        self.assertFalse(renew.converting(PROCESSES, 5))
        self.assertFalse(renew.converting("", 4312))
        self.assertFalse(renew.converting(None, 4312))

    def test_another_process_with_the_same_digits_is_not_its_child(self):
        self.assertFalse(renew.converting("43120 S\n 431 S\n", 4312))

    def test_older_than_its_file_is_stale(self):
        self.assertTrue(renew.stale(began=1000.0, changed=2000.0))

    def test_started_after_its_file_changed_is_not(self):
        self.assertFalse(renew.stale(began=2000.0, changed=1000.0))
        self.assertFalse(renew.stale(began=2000.0, changed=2000.0))

    def test_what_cannot_be_told_is_not_stale(self):
        self.assertFalse(renew.stale(began=None, changed=2000.0))
        self.assertFalse(renew.stale(began=1000.0, changed=None))


class Watched(unittest.TestCase):
    """A film the converter holds for someone is a folder in its cache, whether or not ffmpeg still runs."""

    def test_a_folder_in_the_cache_is_a_film_someone_has(self):
        with tempfile.TemporaryDirectory() as root:
            os.mkdir(os.path.join(root, "0123456789ab"))
            self.assertTrue(renew.watched(root))

    def test_an_empty_cache_is_nobody(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertFalse(renew.watched(root))

    def test_a_stray_file_is_not_a_film(self):
        with tempfile.TemporaryDirectory() as root:
            open(os.path.join(root, ".DS_Store"), "w").close()
            self.assertFalse(renew.watched(root))

    def test_a_cache_that_is_not_there_cannot_be_told(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertIsNone(renew.watched(os.path.join(root, "gone")))

    def test_a_film_held_is_busy_though_its_ffmpeg_has_ended(self):
        # ffmpeg finishes a film long before it's watched to the end: only the folder says someone still has it.
        with tempfile.TemporaryDirectory() as root:
            os.mkdir(os.path.join(root, "0123456789ab"))
            kept = renew.ROOT
            renew.ROOT = root
            try:
                self.assertTrue(renew.busy(977))
            finally:
                renew.ROOT = kept


class Waiting(unittest.TestCase):
    """`wait` with a pretend converter: what launchd says is running, and whether it's converting, look by look."""

    def run_wait(self, pids, busies, looks=10):
        """Each look takes the next of [pids] (what launchd says) and of [busies]; the last of each stays."""
        seen = {"looks": 0, "again": 0, "slept": 0}

        def running():
            seen["looks"] += 1
            return pids[min(seen["looks"] - 1, len(pids) - 1)]

        def busy(pid):
            return busies[min(seen["looks"] - 1, len(busies) - 1)]

        def again():
            seen["again"] += 1

        def sleep(seconds):
            seen["slept"] += 1

        how = renew.wait(7, running=running, busy=busy, again=again, sleep=sleep, looks=looks)
        return how, seen

    def test_started_again_at_once_when_nobody_is_watching(self):
        how, seen = self.run_wait([7], [False])
        self.assertEqual((how, seen["again"], seen["slept"]), ("again", 1, 0))

    def test_waits_out_a_film_and_then_starts_it_again(self):
        how, seen = self.run_wait([7], [True, True, True, False])
        self.assertEqual((how, seen["again"], seen["slept"]), ("again", 1, 3))

    def test_left_alone_once_it_has_started_again_by_itself(self):
        how, seen = self.run_wait([7, 7, 99], [True])
        self.assertEqual((how, seen["again"]), ("gone", 0))

    def test_left_alone_when_it_is_not_running_any_more(self):
        how, seen = self.run_wait([None], [False])
        self.assertEqual((how, seen["again"]), ("gone", 0))

    def test_never_started_again_while_a_film_is_converted(self):
        how, seen = self.run_wait([7], [True], looks=5)
        self.assertEqual((how, seen["again"], seen["slept"]), ("waited", 0, 5))

    def test_left_alone_when_it_cannot_be_told_whether_a_film_is_converted(self):
        how, seen = self.run_wait([7], [None], looks=4)
        self.assertEqual((how, seen["again"]), ("waited", 0))


if __name__ == "__main__":
    unittest.main()
