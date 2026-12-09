"""What relay/relay.py works out without a film or the network: the size it converts to, and what it keeps of what the
Mac Pro's app tells it.

Run from the repository: python3 -m unittest discover -s relay/tests
"""
import os
import sys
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


if __name__ == "__main__":
    unittest.main()
