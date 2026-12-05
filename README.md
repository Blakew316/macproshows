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

What the Mac Pro plays itself depends on its graphics card. With a card macOS decodes video on (H.264 and HEVC both,
as `VTIsHardwareDecodeSupported` says), a film above 1080p plays straight from Drive; if that fails, or the card
doesn't decode both, the app asks the Mac Studio's converter (`relay/relay.py`, port 8790), which fetches the film
from Drive and converts it as it plays with Apple's hardware video engine (ffmpeg with VideoToolbox: decoding,
resizing and encoding all on the media engine).

The converter makes the tallest picture the Mac Pro asks for: 1080p (16 Mbit/s), 1440p (26) or 2160p (45). The Mac
Pro asks for its screen's own size. If it then drops more than a fifth of the frames for twenty seconds, it asks
again a size down, from where the film is, and keeps to that size from then on (`maxHeight` in its settings;
`defaults delete com.blakew316.macproshows maxHeight` lets it try the screen's size again). What it found and asked for is
in `~/Library/Logs/Woodruff Watch.log` on the Mac Pro.

Everything else plays straight from Drive. Set the converter up once on the Mac Studio: `./relay/install.sh` (runs at
login, kept running; log in `~/Library/Logs/macproshows-relay.log`). After that a newer `relay.py` in this folder
takes over by itself, once nobody is watching. The Mac Studio has to be on for converted films.
