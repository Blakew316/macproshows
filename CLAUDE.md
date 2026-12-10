# Woodruff Watch for the Mac Pro

The Mac Pro's film app (macOS 10.13, `Sources/`) and its converter on the Mac Studio (`relay/relay.py`). `README.md`
explains both, the build and how the Mac Pro updates. Work happens on `claude/dazzling-wright-hqsjxu` (the pull request
into `main`); nothing is pushed to `main` without the owner saying so.

## Films from Google Drive: the rule

Every device in the family shares one daily download allowance from Google Drive, and as far as anyone can tell
Google counts what a request asks for, not what is taken. A player that asks for a film "from here to the end" (every
stock one does: AVPlayer, ffmpeg, Media3, a `<video>`) uses it up within a few starts and skips, and then no device in
the house plays anything for up to a day ("downloadQuotaExceeded"). The Google TVs and the LG were fixed on 17 November
2026. This app and its converter were written on 28 November straight at Drive, and brought it back for everyone until
build 96.

- No player and no ffmpeg is ever given Google's address. The app's requests go through its door
  (`Sources/DriveDoor.swift`), the converter's through `relay.py`'s reader: pieces that name their end (64 MB at most),
  each with the sign-in of the moment.
- `relay/tests/test_drive_rule.py` fails when another file names Drive's address for a film, a player or ffmpeg is
  handed it, or a request to Google has no end. `Tests/door/run.sh` (on the Mac Studio) counts every request against a
  stand-in and against a real Google server. Both pass before anything is published.
- Anything new here that reads a film from Drive gets its own count of what it asks before its first release.

## Saying a fix is done

- Tests show the code does what it should. Only the Mac Pro shows it's fixed. Say which has been seen.
- Published isn't installed. The Mac Studio's `~/Library/Logs/macproshows-relay.log` says which build the Mac Pro
  started ("build N: started…") and, from build 96, what each film asked of Google as it closes ("asked Google N
  times…"). Read it before saying which build the Mac Pro is on.
- Builds before 96 look for an update only as the app opens; from 96 on, every ten minutes and never during a film.
- Nobody logs in to the Mac Pro or types commands there, and the owner isn't asked to. The app's own update is the
  only way a build gets there.
- The keys are in `/Users/blake/Developer/macproshows-keys.txt` on the Mac Studio only: never in git, never repeated.
