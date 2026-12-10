"""The rule that keeps films playing in the whole house: nothing here hands Google Drive's address for a film to a
player or to ffmpeg. Both ask "from here to the end of the file", Google counts that against the family's daily
allowance, and when it is used up no device plays anything for up to a day.

The app's requests go through its door (Sources/DriveDoor.swift), the converter's through relay.py's own reader: both
ask in pieces that name their end, and Tests/door counts them. These tests fail when a new file names Drive's address
for a film, or a player or ffmpeg is given it. A new reader gets its own count of what it asks first, then goes on the
list here.

Run from the repository: python3 -m unittest discover -s relay/tests
"""
import glob
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
sys.path.insert(0, os.path.join(HERE, ".."))
import relay  # noqa: E402


def text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


class TheApp(unittest.TestCase):
    def sources(self):
        found = sorted(glob.glob(os.path.join(ROOT, "Sources", "*.swift")))
        self.assertTrue(found, "the app's sources weren't found")
        return found

    def test_only_the_door_and_its_address_name_drives_films(self):
        naming = set(os.path.basename(p) for p in self.sources() if "alt=media" in text(p))
        self.assertEqual(naming - set(["Drive.swift", "DriveDoor.swift"]), set(),
                         "a file outside the door asks Drive for a film's bytes")

    def test_drives_address_goes_to_the_door_and_nowhere_else(self):
        users = []
        for p in self.sources():
            for n, line in enumerate(text(p).splitlines(), 1):
                if "mediaURL(" in line and "func mediaURL" not in line:
                    users.append("%s:%d %s" % (os.path.basename(p), n, line.strip()))
        self.assertEqual(len(users), 1, users)
        self.assertIn("DriveDoor.shared.source", users[0])

    def test_no_player_is_given_googles_address(self):
        for p in self.sources():
            for n, line in enumerate(text(p).splitlines(), 1):
                if re.search(r"AVURLAsset\(|AVPlayerItem\(url|AVPlayer\(url", line):
                    self.assertNotIn("googleapis", line, "%s:%d" % (os.path.basename(p), n))
                    self.assertNotIn("mediaURL", line, "%s:%d" % (os.path.basename(p), n))

    def test_every_request_to_google_names_its_end(self):
        door = text(os.path.join(ROOT, "Sources", "DriveDoor.swift"))
        ranges = re.findall(r'setValue\("bytes=([^"]*)", forHTTPHeaderField: "Range"\)', door)
        self.assertTrue(ranges, "the door's Range wasn't found")
        for r in ranges:
            self.assertFalse(re.search(r"-\s*$", r), "an open-ended Range in the door: bytes=%s" % r)


class TheConverter(unittest.TestCase):
    def test_ffmpeg_reads_from_this_program_never_from_google(self):
        argv = relay.command("http://127.0.0.1:8790/film/abc", 0.0, "/tmp/x", False)
        self.assertFalse([a for a in argv if "googleapis" in a or "Bearer" in a or "Authorization" in a], argv)
        source = text(os.path.join(HERE, "..", "relay.py"))
        for call in re.findall(r"command\(([^,\n]+),", source):
            self.assertNotIn("DRIVE", call, "ffmpeg handed Drive's address: command(%s, …)" % call)

    def test_every_request_to_google_names_its_end(self):
        source = text(os.path.join(HERE, "..", "relay.py"))
        ranges = re.findall(r'"Range":\s*"bytes=([^"]*)"', source)  # what it sends Google (not what ffmpeg sends it)
        self.assertTrue(ranges, "the converter's Range wasn't found")
        for r in ranges:
            self.assertFalse(re.search(r"-\s*$", r), "an open-ended Range in relay.py: bytes=%s" % r)


if __name__ == "__main__":
    unittest.main()
