#!/usr/bin/python3
"""What an app asks of macOS before it starts, read against Apple's own lists for one macOS.

    nm -arch x86_64 -m -u "build/Shows.app/Contents/MacOS/Shows" > asks.txt
    python3 Tests/macos12/check.py /path/to/MacOSX12.3.sdk asks.txt

An SDK holds, for every library of its macOS, a .tbd file: the names that library hands out and the libraries it
hands on (re-exports). An app that asks a library for a name it doesn't have there dies before a line of it runs:
build 80 did, on the Mac Pro's macOS 12, with six of CoreMedia's names asked of Swift's CoreMedia library
(9 December 2026). This says which asks aren't in the lists, library by library. What is asked weakly is left out
(an app opens without it). The Mac Pro's macOS has no SDK of its own on the Mac Studio: one for macOS 12 has to be
fetched, and is read here as text only.

It is Apple's list for that macOS, not the Mac Pro: say which of the two was seen. `asked.txt` is what holds a
build back; this is how a new line for it can be known.
"""
import os
import re
import sys

TARGET = "x86_64-macos"


class Lists:
    def __init__(self, sdk):
        self.sdk = sdk
        self.docs = {}      # install name -> {"names": set, "classes": set, "ivars": set, "hands_on": [install names]}
        self.loaded = set()

    @staticmethod
    def _items(text):
        return [t.strip().strip("'\"") for t in text.replace("\n", " ").split(",") if t.strip()]

    def _read(self, path):
        try:
            raw = open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            return
        for doc in raw.split("--- !tapi-tbd")[1:]:
            name = re.search(r"^install-name:\s*'?([^'\n]+)'?", doc, re.M)
            if not name:
                continue
            d = self.docs.setdefault(name.group(1).strip(), {"names": set(), "classes": set(), "ivars": set(), "hands_on": []})
            for part in re.finditer(r"^(reexported-libraries|exports|reexports):\n((?:[ ]+.*\n?)+)", doc, re.M):
                for block in re.split(r"^\s+- targets:", part.group(2), flags=re.M)[1:]:
                    targets = re.match(r"\s*\[([^\]]*)\]", block, re.S)
                    if not targets or TARGET not in self._items(targets.group(1)):
                        continue
                    for key, val in re.findall(r"^\s+([a-z\-]+):\s*\[([^\]]*)\]", block[targets.end():], re.M | re.S):
                        vals = self._items(val)
                        if part.group(1) == "reexported-libraries" and key == "libraries":
                            d["hands_on"] += vals
                        elif key in ("symbols", "weak-symbols", "thread-local-symbols"):
                            d["names"].update(vals)
                        elif key in ("objc-classes", "objc-eh-types"):
                            d["classes"].update(vals)
                        elif key == "objc-ivars":
                            d["ivars"].update(vals)

    def _load(self, install):
        if install in self.loaded:
            return
        self.loaded.add(install)
        path = os.path.join(self.sdk, install.lstrip("/"))
        for file in (re.sub(r"\.dylib$", "", path) + ".tbd", path + ".tbd"):
            if os.path.isfile(file):
                self._read(file)
                return

    def has(self, install, name, seen=None):
        """True or False; None when the SDK has no list for that library."""
        seen = set() if seen is None else seen
        if install in seen:
            return False
        seen.add(install)
        self._load(install)
        d = self.docs.get(install)
        if d is None:
            return None
        if name in d["names"]:
            return True
        for before in ("_OBJC_CLASS_$_", "_OBJC_METACLASS_$_", "_OBJC_EHTYPE_$_"):
            if name.startswith(before) and name[len(before):] in d["classes"]:
                return True
        if name.startswith("_OBJC_IVAR_$_") and name[len("_OBJC_IVAR_$_"):] in d["ivars"]:
            return True
        return any(self.has(lib, name, seen) for lib in d["hands_on"])


def where(short):
    """The library `nm -m` names [short], as the app asks for it on a macOS that has Swift's libraries."""
    if short.startswith("libswift"):
        return "/usr/lib/swift/%s.dylib" % short
    known = {"libSystem": "/usr/lib/libSystem.B.dylib", "libobjc": "/usr/lib/libobjc.A.dylib",
             "libc++": "/usr/lib/libc++.1.dylib"}
    if short in known:
        return known[short]
    return "/System/Library/Frameworks/%s.framework/Versions/%s/%s" % (short, "C" if short in ("AppKit", "Foundation") else "A", short)


def asks(nm_text):
    """(name, library's short name, asked weakly) for each line of `nm -m -u`; lines it can't read come back as text."""
    out, unread = [], []
    for line in nm_text.splitlines():
        m = re.match(r"^\s*\(undefined\)\s+(weak\s+)?(?:private\s+)?external\s+(\S+)\s+\(from\s+(.+)\)\s*$", line)
        if m:
            out.append((m.group(2), m.group(3), bool(m.group(1))))
        elif line.strip():
            unread.append(line.strip())
    return out, unread


def main(sdk, nm_file):
    lists = Lists(sdk)
    found, unread = asks(open(nm_file, encoding="utf-8", errors="replace").read())
    missing = nolist = good = weak = 0
    for name, short, weakly in found:
        if weakly:
            weak += 1
            continue
        there = lists.has(where(short), name)
        if there:
            good += 1
        elif there is None:
            nolist += 1
            print("no list for %s: %s" % (short, name))
        else:
            missing += 1
            print("NOT THERE: %s, asked of %s" % (name, short))
    for line in unread:
        print("not read: " + line)
    print("%d found, %d not there, %d of a library with no list, %d asked weakly (left out), %d lines not read"
          % (good, missing, nolist, weak, len(unread)))
    return 1 if missing or nolist or unread else 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2]))
