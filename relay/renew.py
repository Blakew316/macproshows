#!/usr/bin/python3
"""Has the Mac Studio's converter start again as a newer relay.py, once nobody is watching. publish.sh runs this
with each build, so nobody has to.

The converter takes a newer relay.py by itself: it stops once nobody is watching, and launchd starts the new one.
One started before it could do that goes on as the old one for good: a newer relay.py pulled onto the Mac Studio
changed nothing until someone started the converter again by hand. So this looks at the converter launchd is
running. When the relay.py it runs is newer than it is, this waits in the background (a day at most) until it
isn't converting a film, and has launchd start it again. A converter that has started again meanwhile is left alone.

Only the converter: the phone remote's meeting point (remote.py) is not touched.

Runs under Apple's /usr/bin/python3 (3.9), standard library only. Its tests: relay/tests/test_renew.py.
"""
import os
import plistlib
import re
import subprocess
import time

LABEL = "com.blakew316.macproshows.relay"
PLIST = os.path.expanduser("~/Library/LaunchAgents/%s.plist" % LABEL)
LOG = os.path.expanduser("~/Library/Logs/macproshows-relay.log")
# Where relay.py keeps the films it's converting, a folder each (its ROOT).
ROOT = os.path.expanduser("~/Library/Caches/macproshows-relay")
# How often it looks while a film is being converted, and how many times (a day of them).
EVERY = 30
LOOKS = 24 * 60 * 60 // EVERY


def log(words):
    try:
        with open(LOG, "a") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + words + "\n")
    except OSError:
        pass


def ask(*command):
    """What [command] printed and how it ended: (text, code). (None, None) when it couldn't be run at all."""
    try:
        r = subprocess.run(list(command), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           universal_newlines=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None, None
    return r.stdout, r.returncode


def pid_in(listing):
    """The process id in what launchctl says of a job: '"PID" = 123;' (launchctl list <label>) or 'pid = 123'
    (launchctl print). None when the job isn't running."""
    m = re.search(r'"PID"\s*=\s*(\d+)\s*;', listing or "") or re.search(r"(?m)^\s*pid\s*=\s*(\d+)\s*$", listing or "")
    return int(m.group(1)) if m else None


def seconds_in(etime):
    """How long a process has run, from ps's etime ([[dd-]hh:]mm:ss), in seconds. None when it isn't one."""
    m = re.match(r"^\s*(?:(?:(\d+)-)?(\d+):)?(\d+):(\d+)\s*$", etime or "")
    if not m:
        return None
    days, hours, minutes, seconds = (int(x) if x else 0 for x in m.groups())
    return ((days * 24 + hours) * 60 + minutes) * 60 + seconds


def running():
    """The converter's process id, as launchd has it. None when it isn't running (or isn't set up on this Mac)."""
    text, code = ask("launchctl", "list", LABEL)
    pid = pid_in(text) if code == 0 else None
    if pid is None:
        text, code = ask("launchctl", "print", "gui/%d/%s" % (os.getuid(), LABEL))
        pid = pid_in(text) if code == 0 else None
    return pid


def script():
    """The relay.py launchd runs (as relay/install.sh wrote it down); this folder's when that can't be read."""
    try:
        with open(PLIST, "rb") as f:
            arguments = plistlib.load(f).get("ProgramArguments") or []
    except Exception:
        arguments = []
    for a in arguments:
        if isinstance(a, str) and a.endswith("relay.py"):
            return a
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "relay.py")


def started(pid):
    """When process [pid] started, in seconds since 1970. None when ps can't say."""
    text, code = ask("ps", "-o", "etime=", "-p", str(pid))
    ran = seconds_in(text) if code == 0 else None
    return None if ran is None else time.time() - ran


def converting(listing, pid):
    """Whether process [pid] has a child still running, in what `ps -A -o ppid= -o stat=` prints: each film being
    converted is an ffmpeg the converter started. (One that has ended and only waits to be collected, state Z,
    doesn't count: it would keep the converter "busy" for good.)"""
    for line in (listing or "").splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0] == str(pid) and not parts[1].startswith("Z"):
            return True
    return False


def watched(root=None):
    """Whether the converter holds a film for someone: relay.py keeps a folder for each in its cache, from the film's
    start until ten minutes after its last part was fetched. (ffmpeg converts a film several times faster than it's
    watched and then only waits to be collected, so "no child running" isn't "nobody watching": the converter was
    started again under a film half watched, and the film stopped.) None when the cache can't be read."""
    try:
        with os.scandir(root or ROOT) as entries:
            return any(e.is_dir() for e in entries)
    except OSError:
        return None


def busy(pid):
    """Whether the converter is converting a film, or holds one that's being watched: True or False. None when that
    can't be told, and it's then left alone."""
    if watched():
        return True
    text, code = ask("ps", "-A", "-o", "ppid=", "-o", "stat=")
    return converting(text, pid) if code == 0 and text else None


def again():
    """Has launchd stop the converter and start it again (as the relay.py that's there now)."""
    log("renew: a newer relay.py is here and nobody is watching: starting the converter again as it")
    ask("launchctl", "kickstart", "-k", "gui/%d/%s" % (os.getuid(), LABEL))


def stale(began, changed):
    """Whether a converter that started at [began] is older than its relay.py, last changed at [changed]."""
    return began is not None and changed is not None and changed > began


def wait(pid, running=running, busy=busy, again=again, sleep=time.sleep, looks=LOOKS):
    """Waits until converter [pid] isn't converting a film, then starts it again: "again". Left alone when it has
    started again meanwhile, by itself or by hand ("gone"), or when it never stopped converting ("waited")."""
    for _ in range(looks):
        if running() != pid:
            return "gone"
        if busy(pid) is False:
            again()
            return "again"
        sleep(EVERY)
    return "waited"


def main():
    pid = running()
    if pid is None:
        return
    try:
        changed = os.path.getmtime(script())
    except OSError:
        return
    if not stale(started(pid), changed):
        return
    # From here in the background, in a session of its own (so it outlives the build that ran publish.sh).
    if os.fork():
        return
    os.setsid()
    try:
        wait(pid)
    finally:
        os._exit(0)


if __name__ == "__main__":
    main()
