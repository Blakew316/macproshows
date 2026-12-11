# Shows

A small Netflix-style app for an older Mac (macOS 10.13 High Sierra, Intel): the family's Movies and TV Shows
folders in Google Drive, each in its own section, played full screen in Apple's player. Nothing else, and nothing
shared with the Woodruff apps.

- Build on a Mac with Xcode: `./build.sh` makes `build/Shows.app` (Intel, macOS 10.13 and later). "How the Mac Pro
  gets a build", below, is how it reaches the Mac Pro.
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

The Mac Pro plays them itself, from Drive, at their full quality, whenever it can. It doesn't go by what the
graphics card says of itself: each film is tried, and the Mac Pro is watched while it plays (`Sources/PlayRules.swift`
has the rules, `Sources/Player.swift` does what they say).

A film goes to the Mac Studio's converter instead only when:

- macOS on the Mac Pro can't open the file, or can't decode its picture or its sound (an MKV; DTS or TrueHD sound);
- its picture is Dolby Vision with no ordinary picture under it, which the Mac Pro shows in the wrong colours;
- it's HDR and the Mac Pro's macOS is older than 10.15, which shows HDR washed out;
- the Mac Pro doesn't keep up with it: under four fifths of the film's frames reach the screen for half a minute of
  steady playing. That film comes from the Mac Studio from then on, and after a second film of the same kind
  (say "HEVC 2160p HDR") goes the same way, so does the whole kind. A film that shows no picture at all for that
  long goes the same way, for that film alone. Nothing is judged while the Mac Pro's screen is dark or locked;
- it keeps stopping on the Mac Pro: opened again where it was four times running without playing on.

What the Mac Pro learned is kept for the Mac as it is (`learned` in its settings): a new graphics card, processor or
macOS is tried afresh. `defaults delete com.blakew316.macproshows learned` forgets it by hand. View > Play Through the
Mac Studio switches the film that's open either way and keeps the pick for that film: picked for the Mac Pro, it
stays there however it looks or goes (HDR on an older macOS and Dolby Vision alone too; only a film macOS can't decode
still goes to the Mac Studio), and it no longer counts against its kind.
`defaults write com.blakew316.macproshows direct4K -bool NO` sends every film above 1080p to the Mac Studio, as it was.

The converter (`relay/relay.py`, port 8790) fetches the film from Drive and converts it as it plays with Apple's
hardware video engine (ffmpeg with VideoToolbox: decoding, resizing and encoding all on the media engine). It makes
the tallest picture the Mac Pro asks for: 1080p (16 Mbit/s), 1440p (26) or 2160p (45). The Mac Pro asks for its
screen's own size. If it then drops more than a fifth of the frames for twenty seconds, it asks again a size down,
from where the film is, and keeps to that size from then on (`maxHeight` in its settings;
`defaults delete com.blakew316.macproshows maxHeight` lets it try the screen's size again). When the Mac Studio doesn't
answer, a film the Mac Pro can play at all plays there after all.

How each film above 1080p played (what its file holds, how many of its frames a second reached the screen, and why
one went to the Mac Studio) is in `~/Library/Logs/Woodruff Watch.log` on the Mac Pro, and the app tells the same to
the converter (`/note`), which keeps it in its own log on the Mac Studio: nobody has to sit at the Mac Pro to know.
A minute after it starts, the app says there what the Mac Pro is (its macOS, processor and graphics card), and
says it again every ten minutes until the Mac Studio has taken it.

Everything else plays on the Mac Pro itself too. Set the converter up once on the Mac Studio: `./relay/install.sh` (runs
at login, kept running; log in `~/Library/Logs/macproshows-relay.log`). After that a newer `relay.py` in this folder
takes over by itself, once nobody is watching; a converter started before it could do that is started again the same
way by `publish.sh`, with each build (`relay/renew.py`). "Nobody is watching" is no film's folder left in the
converter's cache (`~/Library/Caches/macproshows-relay`): a film's is kept until ten minutes after its last part was
fetched. The Mac Studio has to be on for converted films only.

## How the Mac Pro gets a build

`./publish.sh` on the Mac Studio hands over the build in `build/`: the converter there serves it, and iCloud Drive
holds it as "Woodruff Watch for Mac Pro.zip". The app on the Mac Pro looks every ten minutes and as it opens, never
during a film, and puts a newer build in its own place (`Sources/Updater.swift`).

Two things keep the Mac Pro from being left with an app that can't open, which has happened twice (build 80 on
9 December 2026, and what was left of it on 11 December):

- **The build before is kept, and put back.** The update keeps the running build beside it
  (`~/Library/Application Support/Woodruff Watch/before`), puts the new one in and opens it. A build writes its
  number in `opened` there two seconds after it comes up. If the new one hasn't within two minutes, it is closed, the
  build before is put back and opened, the new one's number is written in `failed`, and that build isn't taken
  again: the Mac Pro waits for a newer one and tells the Mac Studio's log
  ("build N was put in and didn't open here"). A build goes in only once the one before it is kept, and however it
  ends the app is opened again. `Sources/Settle.swift` is the program that does it.
- **The app lives in Applications, wherever it was opened.** A copy opened anywhere else (unzipped in iCloud Drive
  or Downloads) copies itself into Applications, over whatever is there unless that is the same build or a newer
  one that has come up on this Mac, and that one is opened (`Sources/Home.swift`). So by hand it is: double-click
  the zip in iCloud Drive, double-click the Woodruff Watch that appears. Nothing is dragged, and nothing else is in
  the zip to open instead.

And one thing keeps such a build from being made: `build.sh` refuses a build that asks macOS, before it starts, for
anything not on the list of what a build seen open on the Mac Pro asked (`asked.txt`, which says how a line is
added), and `publish.sh` refuses a build that wasn't compared. Swift's own libraries are checked against the copies
the app carries. `Tests/macos12/check.py` reads a build's asks against Apple's own lists for macOS 12, for when a
line has to be added. The app tells the Mac Studio's log where it is running from as it starts
("…; running from /Applications/Woodruff Watch.app").

Before a build is published, on the Mac Studio: `Tests/run.sh` (it runs the update's program under `/bin/sh` against
stand-ins), `Tests/update/run.sh` (a small app with the real `Home.swift` and `Updater.swift` settles into a folder
standing for Applications and is offered a build that opens, one that can't, and another: about two minutes, nothing
shown), and the app's own launch check (`-check <folder>`), whose `opened` file there has to hold the build's number.

## How a film is asked of Google Drive

Google gives each file a daily download allowance. It doesn't say how it counts, but a request seems to count as
what it names, not what is sent. Apple's player names "from here to the film's last byte" at every start, skip and
try again, and takes a few megabytes of it; ffmpeg does the same. A few of those on a 50-80 GB film used the film's
allowance up, and Google then refused the film to every device in the house for up to a day ("downloadQuotaExceeded";
the TVs say "its daily limit"). Builds up to 84 asked that way.

Nothing here asks Google that way now:

- The player asks the app's own line (`Sources/DriveDoor.swift`: 127.0.0.1 only, on a path only the app knows), and
  that asks Google for 8 MB at a new place, then twice as much each time the read carries straight on, up to 64 MB
  (`Sources/DrivePieces.swift`; the Google TVs' sizes). The next piece is asked for only once the player has taken
  the last.
- Each part of a film is asked of Google once. Apple's player takes about ten megabytes at a request, hangs up and
  asks again from where it was; asked afresh at each, Google was asked for about twice what the player took. So a
  piece is kept in the app while the film reads on from it (three to a film, in memory, gone when the film
  closes), and the player's next request is answered from it.
- Each piece goes with whatever Google sign-in is good at that moment, so a film no longer carries the one it was
  opened with. A piece Google's line drops is asked for again at once from where it stopped, 8 MB at first, not
  the rest of the piece each time.
- Google is asked for the film as it is, never packed (`Accept-Encoding: identity`). Left to itself the app says
  it takes gzip, and a server of Google's that packs a file counts the range in the packed copy.
- When Google won't send the film, the window says why (its daily limit in the TVs' words; nobody signed in; the
  file gone), and a film at its limit is left alone for five minutes however often it's asked for.
- Only the film's own reader is answered: the film is opened with a mark, and a request without it gets a 401.
  Apple's player has a second reader that sends nothing the film was opened with. Google always turned it away (it
  has no sign-in); answered, it reads the whole film again 64 KB at a request, a hundred requests a second.
- The converter asks the same way: ffmpeg reads the film from `relay.py` itself (`/film/`), which asks Google in
  the same pieces with the sign-in the Mac Pro hands it, renewed every ten minutes (`/token`). When Google stops
  sending it, the Mac Pro is told why (`/why`) and says so.
- When a film closes, what was asked of Google for it goes into the Mac Studio's log: "asked Google 41 times for
  1.9 GB in all (the most in one: 64 MB), was sent 1.9 GB, and the player took 1.8 GB". No "most in one" above
  64 MB, and "in all" close to what the player took, is the check.

`Tests/door/run.sh` (a Mac with Xcode and ffmpeg; about ten minutes, nothing shown or heard) tries that line
against a stand-in for Drive that writes down every request it is sent. It asks the line for a film of random
bytes the way the player does and checks every byte that comes, then does the same with a public file on one of
Google's own servers (not Drive: nobody signs in). It plays a film with Apple's player the old way,
so the list is seen to catch it, then through the line: playing, skips, a sign-in that runs out, a line that drops,
Google too busy, its daily limit, a pause, the film closed. And it converts a film with the Mac Studio's converter
and ffmpeg against the same stand-in. `LINE="lag=150&mbps=300"` makes the stand-in as slow as a line to Google. It
isn't part of the check on GitHub.

## The iPhone remote

Woodruff Remote (`remote-ios/`) is the Mac Pro's trackpad and keyboard: the Mac Pro has no others. It has four
pages and the library's search: Mac (the trackpad), Watch, Commands and Settings.

- Two ways in. From anywhere, the phone and the Mac Pro meet at the Mac Studio (`relay/remote.py`, port 8792,
  reached through Tailscale Funnel). On the home network the phone also connects straight to the Mac Pro (port
  8793, `Shared/`), which is quicker and needs no internet; that line is encrypted with the remote key
  (`remote.key=` in the keys file). The phone uses the direct line whenever it's up and falls back by itself: it
  calls every address the Mac Pro gave it at nearly the same moment and takes the first to answer, and makes both
  lines again as soon as it moves to another network. The first time, iOS asks whether the app may find devices
  on the local network: without that it only goes through the Mac Studio.
- A Mac's own keys. The Commands page lists what a Mac's menus and keyboard do, each with its shortcut beside it
  as a menu writes them (Mission Control, Switch App, Spotlight, Force Quit, Copy and Paste, the media keys); a
  tap carries one out and the field at its top finds one by name. Under the list are the keys an iPhone's
  keyboard hasn't and F1 to F12, drawn as a keyboard's. The list is `remote-ios/Sources/MacCommands.swift`: a
  command is added there and nowhere else.
- The Mac page is the trackpad, with Escape, Control, Option, Command and Shift in its bottom edge (a flick down
  puts them away). A modifier tapped once goes with the next key or click, so Command and then a tap is a
  Command-click; tapped twice it's held on the Mac Pro until tapped again. The keyboard panel has the same row,
  and Tab and the arrows under it. Settings chooses what else is on the Mac page (a strip of shortcut keys, the
  keyboard's button), the tracking speed and the scrolling's direction, and whether the password is asked for
  when the Mac Pro locks. Beside the chip that says the Mac Pro is there is Wake Display, for a television that
  was switched off and on and came back showing nothing: the Mac Pro looks again at what's plugged into it, as
  Detect Displays in System Preferences does, and a television it saw all along is set to another mode for a
  moment and back, which starts the picture afresh as pulling the cable out and in does (`Sources/Display.swift`).
  The button says so when the Mac Pro sees no screen at all, and the Mac Pro's sheet says which it sees. Looking
  again while awake doesn't always find a television (on 10 December 2026 the Mac Pro, awake and unlocked, went on
  saying it saw none), so the button then offers to put the Mac Pro to sleep and wake it, which has its graphics
  card find what's plugged in from nothing: the Mac Studio wakes it over the home network, and it's offered only
  to a Mac Pro that says it wakes for that (`DisplayNap` in `remote-ios/Sources/DisplayWake.swift`). What the Mac
  Pro says of its display, what was asked of it and what its own look saw are in the Mac Studio's
  `~/Library/Logs/macproshows-remote.log` and `macproshows-relay.log`: nobody logs in to the Mac Pro to find out. A
  Woodruff Watch from before this can only have its display put out and lit again, which brought no picture back.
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
  `python3 -m unittest discover -s relay/tests` (the meeting point and the converter). The check on GitHub runs them and builds both
  apps on a Mac. A change to the iPhone app also gets pictures of it from a simulator there (`remote-ios/shots.sh`,
  kept with the run), to look at before a build goes to the iPhones.
