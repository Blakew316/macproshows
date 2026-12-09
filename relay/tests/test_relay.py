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
