import AppKit
import AVKit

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
    /// Bigger than 1080p: played as the Mac Studio's 1080p conversion, which begins at [offset] seconds into the film.
    private let big: Bool
    private var viaStudio = false
    private var offset = 0.0
    private let durationMs: Double?

    /// Where the Mac Studio's converter answers (relay/relay.py there).
    static var studio: String { return UserDefaults.standard.string(forKey: "studio") ?? "Blakes-Mac-Studio.local" }

    init(file: String, name: String, titleID: String, from: Double) {
        self.file = file; self.name = name; self.titleID = titleID; lastPos = from
        let v = Library.shared.video(file)
        big = v.big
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
        placed = false
        Google.token { [weak self] t in
            guard let self = self else { return }
            guard case .success(let token) = t else { self.fail("Not signed in to Google. Close this and sign in again."); return }
            if self.big { self.openViaStudio(at: seconds, token: token); return }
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
            guard let self = self else { return }
            guard let host = host else {
                self.fail("This film is bigger than 1080p, too much for this Mac to play itself, and the Mac Studio, which converts it, didn't answer. Make sure it's on, then try again.")
                return
            }
            self.openViaStudio(at: seconds, token: token, host: host)
        }
    }

    private func openViaStudio(at seconds: Double, token: String, host: String) {
        let base = "http://\(host):8790"
        var r = URLRequest(url: URL(string: "\(base)/start?id=\(file)&from=\(Int(seconds))")!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 75
        URLSession.shared.dataTask(with: r) { [weak self] data, resp, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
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
            if reopens < 4 {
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
