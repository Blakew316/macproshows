# Shows

A small Netflix-style app for an older Mac (macOS 10.13 High Sierra, Intel): the family's Movies and TV Shows
folders in Google Drive, each in its own section, played full screen in Apple's player. Nothing else, and nothing
shared with the Woodruff apps.

- Build on a Mac with Xcode: `./build.sh` makes `build/Shows.app` (Intel, macOS 10.13 and later). Copy it to the
  Mac Pro's Applications folder; the first time, right-click it and choose Open.
- Keys: the Google client secret and the TMDB read token are built into the app from `~/Developer/macproshows-keys.txt`
  on the Mac Studio (lines `google.secret=` and `tmdb.key=`), never kept here. Without them, the sign-in page asks for
  the secret.
- First run: type in the Google client secret of the "Shows" Desktop app client (Google Cloud Console, Credentials)
  and, optionally, a TMDB key for posters; then sign in to Google in the browser. Both are kept in that Mac's
  keychain, never in this repository.
- Where each video was left off is kept on that Mac (Continue Watching).
- Apple's player on High Sierra plays MP4, M4V and MOV (H.264, and HEVC slowly in software). MKV files and DTS or
  TrueHD sound can't be played there; the app says so.

## Films above 1080p

The Mac Pro can't play 4K itself. For a film bigger than 1080p, the app asks the Mac Studio's converter
(`relay/relay.py`, port 8790), which fetches the film from Drive and converts it to 1080p as it plays with Apple's
hardware video engine (ffmpeg with VideoToolbox: decoding, resizing and encoding all on the media engine; a 4K film
costs about half of one processor core while it converts, about six times faster than it plays). Everything else
plays straight from Drive. Set it up once on the Mac Studio: `./relay/install.sh` (runs at login, kept running; log
in `~/Library/Logs/macproshows-relay.log`). The Mac Studio has to be on for 4K films.

## The iPhone remote

Woodruff Remote (`remote-ios/`) is the Mac Pro's trackpad, keyboard and remote: the Mac Pro has no others.

- Two ways in. From anywhere, the phone and the Mac Pro meet at the Mac Studio (`relay/remote.py`, port 8792,
  reached through Tailscale Funnel). On the home network the phone also connects straight to the Mac Pro (port
  8793, `Shared/`), which is quicker and needs no internet; that line is encrypted with the remote key
  (`remote.key=` in the keys file). The phone uses the direct line whenever it's up and falls back by itself. The
  first time, iOS asks whether the app may find devices on the local network: without that it only goes through
  the Mac Studio.
- A Mac's own keys. The keyboard panel has Control, Option, Command and Shift, and under them one of four pages:
  the keys an iPhone's keyboard hasn't (Esc, Tab, Delete, Return, the arrows, Home to Page Down), the common
  shortcuts, the media keys, and F1 to F12. Every key has its word on it and each page fits the panel, so nothing
  is off its edge. A modifier tapped once goes with the next key; tapped twice it's held on the Mac Pro until
  tapped again, so the trackpad can Command-click.
- The helper. The pointer and keys are worked by a small app inside Woodruff Watch, Woodruff Watch Control
  (`control/`). It needs macOS's Accessibility permission, given once on the Mac Pro (System Preferences, Security
  & Privacy, Privacy, Accessibility); it asks by itself the first time, and the pointer goes on working through the
  helper before it until then. It's installed again only when its own code changes, so the permission is kept
  from one update of Woodruff Watch to the next.
- Locked and asleep. When the Mac Pro is locked the phone asks for its password and the helper types it at the
  locked screen; it's kept nowhere. A Mac Pro that's asleep is woken by the Mac Studio calling it on the home
  network, which needs "Wake for network access" in Energy Saver on the Mac Pro; the phone can also keep it from
  sleeping by itself.
- What isn't passed on. Command-Q and Command-W in front of Woodruff Watch itself, and Shift-Command-Q anywhere:
  they'd quit it or log out, and the phone couldn't bring it back.
- Tests: `Tests/run.sh` (the Swift that needs no Mac or iPhone), `control/tests/run.sh` (the helper),
  `python3 -m unittest discover -s relay/tests` (the meeting point). The check on GitHub runs them and builds both
  apps on a Mac. A change to the iPhone app also gets pictures of it from a simulator there (`remote-ios/shots.sh`,
  kept with the run), to look at before a build goes to the iPhones.
