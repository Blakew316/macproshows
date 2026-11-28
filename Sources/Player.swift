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

    init(file: String, name: String, titleID: String, from: Double) {
        self.file = file; self.name = name; self.titleID = titleID; lastPos = from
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
            let asset = AVURLAsset(url: Drive.mediaURL(self.file), options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(token)"]])
            let item = AVPlayerItem(asset: asset)
            self.statusWatch = item.observe(\.status) { [weak self] item, _ in
                DispatchQueue.main.async { self?.changed(item, from: seconds) }
            }
            self.player.replaceCurrentItem(with: item)
            self.player.play()
        }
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
            let at = player.currentTime().seconds.isFinite && player.currentTime().seconds > 1 ? player.currentTime().seconds : lastPos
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
        let pos = player.currentTime().seconds, dur = item.duration.seconds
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
