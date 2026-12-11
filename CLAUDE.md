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

## A build that can't open

Twice the Mac Pro was left with an app that couldn't open and nothing to fetch a better one: build 80 died before it
started (9 December 2026), and the build sent to mend it was run from where it was unzipped, so the dead one stayed
in Applications and was what opened after a restart (11 December). `README.md`, "How the Mac Pro gets a build", has
what stops both now.

- `asked.txt` is the list of what the app may ask of macOS before it starts. A line is added only with how it's
  known that the Mac Pro's macOS has it. Opening on the Mac Studio isn't knowing: its macOS is newer.
- Nothing is published before `Tests/update/run.sh` passes on the Mac Studio and the launch check's `opened` file
  holds the build's number. Every build has to go on writing that mark (`Home.cameUp`): the update before it puts
  the older build back when it isn't written.
- Whatever is handed to the owner to open by hand holds one thing to open, and it's the app. Say where the Mac Pro
  is running from only from what it reports, not from what it was told to do.

## Saying a fix is done

- Tests show the code does what it should. Only the Mac Pro shows it's fixed. Say which has been seen.
- Published isn't installed. The Mac Studio's `~/Library/Logs/macproshows-relay.log` says which build the Mac Pro
  started ("build N: started…") and, from build 96, what each film asked of Google as it closes ("asked Google N
  times…"). Read it before saying which build the Mac Pro is on.
- Builds before 96 look for an update only as the app opens; from 96 on, every ten minutes and never during a film.
- Nobody logs in to the Mac Pro or types commands there, and the owner isn't asked to. The app's own update is the
  only way a build gets there; when no app there can open, it is the zip in iCloud Drive, opened by the owner once.
- The keys are in `/Users/blake/Developer/macproshows-keys.txt` on the Mac Studio only: never in git, never repeated.
