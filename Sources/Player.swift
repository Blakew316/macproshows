import AppKit
import AVKit
import VideoToolbox

/// What this Mac can play, and how big a picture is worth asking the Mac Studio for. The Mac Pro's graphics card
/// decides most of it: with a card macOS decodes video on (H.264 and HEVC), films above 1080p play straight from
/// Drive; otherwise the Mac Studio converts them, to the tallest picture this Mac's screen shows and this Mac keeps
/// up with (it starts at the screen's size and steps down by itself if frames are dropped: `PlayerWindow.keep`).
enum Picture {
    static let h264 = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
    static let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
    private static let sizes = [1080, 1440, 2160]

    /// Films above 1080p play straight from Drive: the graphics card decodes both kinds of video they come in.
    /// (`defaults write … direct4K -bool` says otherwise, either way.)
    static var direct4K: Bool {
        if UserDefaults.standard.object(forKey: "direct4K") != nil { return UserDefaults.standard.bool(forKey: "direct4K") }
        return h264 && hevc
    }

    /// The tallest screen's height in pixels.
    private static var screen: Int {
        return NSScreen.screens.map { Int(($0.frame.height * $0.backingScaleFactor).rounded()) }.max() ?? 1080
    }

    /// The tallest picture to ask the Mac Studio for: the screen's own size, no taller than this Mac has kept up
    /// with ("maxHeight", lowered by `stepDown`).
    static var tallest: Int {
        let fits = sizes.last(where: { $0 <= max(1080, screen) }) ?? 1080
        let kept = UserDefaults.standard.integer(forKey: "maxHeight")
        return kept >= 1080 ? min(fits, kept) : fits
    }

    /// This Mac dropped frames at [height]: the next size down from now on. False when there's none.
    static func stepDown(from height: Int) -> Bool {
        guard let lower = sizes.last(where: { $0 < height }) else { return false }
        UserDefaults.standard.set(lower, forKey: "maxHeight")
        return true
    }

    static var words: String {
        return "video on the graphics card: H.264 \(h264 ? "yes" : "no"), HEVC \(hevc ? "yes" : "no"); screen \(screen) tall; asking for up to \(tallest)p"
    }
}

/// A film or episode, full screen, in Apple's player, straight from Google Drive. Where it got to is kept every ten
/// seconds and as it closes. Google's sign-in lasts an hour: when the player is turned away part-way, it's opened
/// again with a new one, at the same place.
final class PlayerWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let file: String, name: String, titleID: String
    private let view = AVPlayerView()
    private let player = AVPlayer()
    private var statusWatch: NSKeyValueObservation?
    private var ticker: Any?
    private var lastPos: Double
    private var reopens = 0
    private var placed = false
    /// Bigger than 1080p. Played straight from Drive when this Mac's graphics card decodes it (`Picture.direct4K`),
    /// else as the Mac Studio's conversion, which begins at [offset] seconds into the film.
    private let big: Bool
    /// Asked of the Mac Studio (a big film this Mac can't decode itself, or one it tried and couldn't play).
    private var useStudio: Bool
    private var viaStudio = false
    /// How tall a picture the Mac Studio was asked for, and how it's going: frames dropped as last counted, and how
    /// many looks in a row dropped too many.
    private var asked = 0
    private var droppedSeen = 0
    private var slowLooks = 0
    /// The window is closing or closed: nothing is opened again from here on.
    private var closed = false
    private var offset = 0.0
    private let durationMs: Double?

    /// Where the Mac Studio's converter answers (relay/relay.py there).
    static var studio: String { return UserDefaults.standard.string(forKey: "studio") ?? "Blakes-Mac-Studio.local" }

    init(file: String, name: String, titleID: String, from: Double) {
        self.file = file; self.name = name; self.titleID = titleID; lastPos = from
        let v = Library.shared.video(file)
        big = v.big
        useStudio = v.big && !Picture.direct4K
        durationMs = v.durationMs
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = name
        w.backgroundColor = .black
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.center()
        super.init(window: w)
        w.delegate = self
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        w.contentView = view
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak self] _ in self?.keep() }
        NotificationCenter.default.addObserver(self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        open(at: from)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        if window?.styleMask.contains(.fullScreen) == false { window?.toggleFullScreen(nil) }
    }

    private func open(at seconds: Double) {
        guard !closed else { return }
        placed = false
        Google.token { [weak self] t in
            guard let self = self, !self.closed else { return }
            guard case .success(let token) = t else { self.fail("Not signed in to Google. Close this and sign in again."); return }
            if self.useStudio { self.openViaStudio(at: seconds, token: token); return }
            self.viaStudio = false
            self.offset = 0
            let asset = AVURLAsset(url: Drive.mediaURL(self.file), options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(token)"]])
            let item = AVPlayerItem(asset: asset)
            self.statusWatch = item.observe(\.status) { [weak self] item, _ in
                DispatchQueue.main.async { self?.changed(item, from: seconds) }
            }
            self.player.replaceCurrentItem(with: item)
            self.player.play()
        }
    }

    /// A film above 1080p: the Mac Studio fetches it, converts it to 1080p with its video engine, and hands it on.
    private func openViaStudio(at seconds: Double, token: String) {
        Studio.find { [weak self] host in
            guard let self = self, !self.closed else { return }
            guard let host = host else {
                self.fail("This film is bigger than 1080p, too much for this Mac to play itself, and the Mac Studio, which converts it, didn't answer. Make sure it's on, then try again.")
                return
            }
            self.openViaStudio(at: seconds, token: token, host: host)
        }
    }

    private func openViaStudio(at seconds: Double, token: String, host: String) {
        let base = "http://\(host):8790"
        let tall = Picture.tallest
        asked = tall
        droppedSeen = 0
        slowLooks = 0
        Log.note("asking the Mac Studio for \(name) at up to \(tall)p (\(Picture.words))")
        var r = URLRequest(url: URL(string: "\(base)/start?id=\(file)&from=\(Int(seconds))&max=\(tall)")!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 75
        URLSession.shared.dataTask(with: r) { [weak self] data, resp, err in
            DispatchQueue.main.async {
                guard let self = self, !self.closed else { return }
                let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let path = j?["playlist"] as? String, let url = URL(string: base + path) else {
                    let why = (j?["error"] as? String) ?? err?.localizedDescription ?? "it didn't answer"
                    self.fail("This film is bigger than 1080p, too much for this Mac to play itself, and the Mac Studio couldn't convert it (\(why)). Make sure the Mac Studio is on, then try again.")
                    return
                }
                self.viaStudio = true
                self.offset = seconds
                let item = AVPlayerItem(url: url)
                self.statusWatch = item.observe(\.status) { [weak self] item, _ in
                    DispatchQueue.main.async { self?.changed(item, from: 0) }
                }
                self.player.replaceCurrentItem(with: item)
                self.player.play()
            }
        }.resume()
    }

    private func changed(_ item: AVPlayerItem, from seconds: Double) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            if !placed, seconds > 5 {
                placed = true
                player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 2, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 2, preferredTimescale: 600))
            }
            placed = true
        case .failed:
            // The hour's sign-in ran out, or the connection dropped: opened again where it was, a few times.
            let now = player.currentTime().seconds
            let at = now.isFinite && now > 1 ? offset + now : lastPos
            if big && !useStudio {
                // Straight from Drive didn't play here after all: the Mac Studio's conversion instead.
                Log.note("\(name) didn't play straight from Drive (\(item.error?.localizedDescription ?? "no reason given")); asking the Mac Studio")
                useStudio = true
                open(at: at)
            } else if reopens < 4 {
                reopens += 1
                Google.dropToken()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.open(at: at) }
            } else {
                let why = item.error?.localizedDescription ?? "it couldn't be played"
                fail("This video can't be played here (\(why)). Films in MKV, or with DTS or TrueHD sound, need a newer player.")
            }
        default: break
        }
    }

    private func keep() {
        guard let item = player.currentItem, placed else { return }
        let pos = offset + player.currentTime().seconds
        let dur = durationMs.map { $0 / 1000 } ?? item.duration.seconds
        guard pos.isFinite, pos > 0 else { return }
        lastPos = pos
        Progress.save(file, pos: pos, dur: dur, titleID: titleID, label: name)
        if player.rate > 0 { reopens = 0 }
        watchFrames(item, at: pos)
    }

    /// The Mac Studio's conversion, looked at every ten seconds: when this Mac drops more than a fifth of the frames
    /// two looks running, the picture is too big for it. The film is asked for again a size down, from where it is,
    /// and that size is kept for next time.
    private func watchFrames(_ item: AVPlayerItem, at pos: Double) {
        guard viaStudio, !closed, player.rate > 0, let e = item.accessLog()?.events.last else { return }
        let total = e.numberOfDroppedVideoFrames
        let dropped = total >= droppedSeen ? total - droppedSeen : total
        droppedSeen = total
        slowLooks = dropped > 48 ? slowLooks + 1 : 0
        guard slowLooks >= 2, Picture.stepDown(from: asked) else { return }
        Log.note("\(name) at \(asked)p dropped \(dropped) frames in ten seconds, twice: down to \(Picture.tallest)p from now on")
        slowLooks = 0
        player.pause()
        open(at: pos)
    }

    @objc private func ended(_ n: Notification) {
        guard (n.object as? AVPlayerItem) === player.currentItem else { return }
        Progress.forget(file)
        placed = false
        close()
    }

    private func fail(_ words: String) {
        guard let w = window else { return }
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
        let a = NSAlert()
        a.messageText = "Can't Play \(name)"
        a.informativeText = words
        a.beginSheetModal(for: w) { [weak self] _ in self?.close() }
    }

    // MARK: For the phone remote (Remote.swift)

    /// Where it is in the film, in seconds from its start.
    var position: Double {
        let now = player.currentTime().seconds
        return offset + (now.isFinite ? now : 0)
    }
    var length: Double {
        if let ms = durationMs { return ms / 1000 }
        let d = player.currentItem?.duration.seconds ?? 0
        return d.isFinite ? offset + d : 0
    }
    var paused: Bool { return player.rate == 0 }
    var title: String { return name }
    var titleKey: String { return titleID }

    /// The film's own volume, 0–100 (for when this Mac's sound can't be turned up or down: HDMI to a TV).
    var filmVolume: Int {
        get { return Int((player.volume * 100).rounded()) }
        set { player.volume = Float(max(0, min(100, newValue))) / 100 }
    }

    func togglePlay() { if player.rate > 0 { player.pause() } else { player.play() } }

    /// To [target] seconds into the film. The Mac Studio's conversion only reaches so far: past it (or before where
    /// it began), it's started again from there.
    func seek(to target: Double) {
        let t = max(0, length > 0 ? min(target, length - 2) : target)
        let local = t - offset
        if viaStudio {
            let reach = player.currentItem?.seekableTimeRanges.map { $0.timeRangeValue }.map { $0.start.seconds + $0.duration.seconds }.max() ?? 0
            if local < 0 || local > reach {
                player.pause()
                lastPos = t
                open(at: t)
                return
            }
        }
        player.seek(to: CMTime(seconds: local, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    func windowWillClose(_ notification: Notification) {
        closed = true
        keep()
        player.pause()
        if let t = ticker { player.removeTimeObserver(t) }
        ticker = nil
        statusWatch = nil
        NotificationCenter.default.removeObserver(self)
        player.replaceCurrentItem(with: nil)
        onClose?()
    }
}
