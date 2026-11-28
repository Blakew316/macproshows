# Shows

A small Netflix-style app for an older Mac (macOS 10.13 High Sierra, Intel): the family's Movies and TV Shows
folders in Google Drive, each in its own section, played full screen in Apple's player. Nothing else, and nothing
shared with the Woodruff apps.

- Build on a Mac with Xcode: `./build.sh` makes `build/Shows.app` (Intel, macOS 10.13 and later). Copy it to the
  Mac Pro's Applications folder; the first time, right-click it and choose Open.
- First run: type in the Google client secret of the "Shows" Desktop app client (Google Cloud Console, Credentials)
  and, optionally, a TMDB key for posters; then sign in to Google in the browser. Both are kept in that Mac's
  keychain, never in this repository.
- Where each video was left off is kept on that Mac (Continue Watching).
- Apple's player on High Sierra plays MP4, M4V and MOV (H.264, and HEVC slowly in software). MKV files and DTS or
  TrueHD sound can't be played there; the app says so.
