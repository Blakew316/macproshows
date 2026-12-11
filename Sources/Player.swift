import AppKit
import AVKit
import Metal
import VideoToolbox

/// CoreMedia's own functions, found by name while the app runs, and its names written out. Asked for in the
/// ordinary way, the app is built to look for them in Swift's CoreMedia library, and the one in the Mac Pro's macOS
/// (12) doesn't have them: build 80 died there before it opened. (`build.sh` refuses a build that asks a Swift
/// library for anything an older macOS doesn't have there.)
enum Core {
    private static let media = dlopen("/System/Library/Frameworks/CoreMedia.framework/CoreMedia", RTLD_LAZY)
    private typealias Kind = @convention(c) (CMFormatDescription) -> UInt32
    private typealias Extra = @convention(c) (CMFormatDescription, CFString) -> Unmanaged<AnyObject>?
    private static let kindOf = media.flatMap { dlsym($0, "CMFormatDescriptionGetMediaSubType") }.map { unsafeBitCast($0, to: Kind.self) }
    private static let extraOf = media.flatMap { dlsym($0, "CMFormatDescriptionGetExtension") }.map { unsafeBitCast($0, to: Extra.self) }

    /// True when both were found.
    static var found: Bool { return kindOf != nil && extraOf != nil }
    /// The picture's four-letter code as a number (0 when it couldn't be asked).
    static func kind(_ d: CMFormatDescription) -> UInt32 { return kindOf?(d) ?? 0 }
    /// What the format says under [key].
    static func extra(_ d: CMFormatDescription, _ key: String) -> Any? { return extraOf?(d, key as CFString)?.takeUnretainedValue() }
}

/// What this Mac plays itself, what it has learned of itself, and how big a picture is worth asking the Mac Studio
/// for. A film above 1080p plays straight from Drive, at its full quality, whenever this Mac can (PlayRules): it's
/// tried, and this Mac is watched while it plays. Only a film it can't play, or doesn't keep up with, comes as the Mac
/// Studio's conversion, at the tallest picture this Mac's screen shows and this Mac keeps up with (it starts at the
/// screen's size and steps down by itself if frames are dropped: `PlayerWindow.watchFrames`).
enum Picture {
    static let h264 = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
    static let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
    private static let sizes = [1080, 1440, 2160]

    /// Films above 1080p are tried straight from Drive. (`defaults write com.blakew316.macproshows direct4K -bool NO`
    /// asks the Mac Studio for every one of them instead.)
    static var direct4K: Bool {
        if UserDefaults.standard.object(forKey: "direct4K") != nil { return UserDefaults.standard.bool(forKey: "direct4K") }
        return true
    }

    /// This Mac: its macOS, processor and graphics card, and whether macOS decodes video on the card. What it learned
    /// of itself is kept for this Mac as it is now (`learned`): a new card, processor or macOS is tried afresh.
    static let machine: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chars = [CChar](repeating: 0, count: max(size, 1) + 1)
        sysctlbyname("machdep.cpu.brand_string", &chars, &size, nil, 0)
        let processor = String(cString: chars).trimmingCharacters(in: .whitespaces)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let card = MTLCreateSystemDefaultDevice()?.name ?? "no Metal graphics card"
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(processor) (\(ProcessInfo.processInfo.activeProcessorCount) threads), \(card); "
            + "video decoded on the card: H.264 \(h264 ? "yes" : "no"), HEVC \(hevc ? "yes" : "no")"
    }()

    /// What was learned on this Mac as it was (another card, processor or macOS) is forgotten, with the size it
    /// stepped down to and whether it counts the frames it shows: once, before anything kept here is read or
    /// written, whenever that first is (a film can be opened before `settle`).
    private static let asItIs: Void = {
        let kept = UserDefaults.standard
        if kept.dictionary(forKey: "learned")?["machine"] as? String != machine {
            kept.removeObject(forKey: "maxHeight")
            kept.removeObject(forKey: "countsFrames")
            kept.set(PlayRules.Learned.from(nil, machine: machine).stored, forKey: "learned")
        }
    }()

    /// What this Mac has learned of itself: the films and kinds of film it didn't keep up with, and the family's
    /// picks in the menu.
    static var learned: PlayRules.Learned {
        get { _ = asItIs; return PlayRules.Learned.from(UserDefaults.standard.dictionary(forKey: "learned"), machine: machine) }
        set { _ = asItIs; UserDefaults.standard.set(newValue.stored, forKey: "learned") }
    }

    /// This Mac has counted the frames it shows, in some film: from then on none at all is a picture standing
    /// still, in a film opened later too (PlayRules.KeepsUp).
    static var countsFrames: Bool {
        get { _ = asItIs; return UserDefaults.standard.bool(forKey: "countsFrames") }
        set { _ = asItIs; UserDefaults.standard.set(newValue, forKey: "countsFrames") }
    }

    /// A minute after the app starts (main.swift): the Mac Studio's log is told what this Mac is and where the
    /// app is running from, until it has taken it. (Where from: on 9 December 2026 a build was running from the
    /// folder it was unzipped in, with a dead one in Applications, and nothing said so.)
    static func settle() {
        _ = asItIs
        Log.tell("started on \(machine); screen \(screen) tall; running from \(Updater.home)", untilTaken: true)
    }

    /// The file's track behind one of a playing film's (none while its file isn't read yet).
    static func assetTrack(_ t: AVPlayerItemTrack) -> AVAssetTrack? { return t.assetTrack }

    /// What [item]'s file holds, read off its tracks once it's ready to play.
    static func film(_ item: AVPlayerItem) -> PlayRules.Film {
        var f = PlayRules.Film()
        var sound = false, soundDecodes = false
        for t in item.tracks {
            guard let a = assetTrack(t) else { continue }
            if a.mediaType == .audio {
                sound = true
                if a.isDecodable { soundDecodes = true }
            }
            guard a.mediaType == .video, f.codec.isEmpty, let first = a.formatDescriptions.first else { continue }
            let d = first as! CMFormatDescription
            let code = Core.kind(d)
            f.codec = code == 0 ? "" : String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }, encoding: .ascii) ?? ""
            let size = a.naturalSize.applying(a.preferredTransform)
            f.width = PlayRules.whole(Double(abs(size.width)))
            f.height = PlayRules.whole(Double(abs(size.height)))
            let rate = Double(a.nominalFrameRate)
            f.rate = rate.isFinite && rate > 0 ? rate : 0
            f.pictureDecodes = a.isDecodable
            if let curve = Core.extra(d, "CVImageBufferTransferFunction") as? String {
                f.hdr = curve == "SMPTE_ST_2084_PQ" || curve == "ITU_R_2100_HLG"
            }
            // Dolby Vision says of itself whether an ordinary picture lies under it; one that says nothing has none.
            var note: [UInt8]?
            if let atoms = Core.extra(d, "SampleDescriptionExtensionAtoms") as? [String: Any] {
                for key in ["dvcC", "dvvC"] { if let bytes = atoms[key] as? Data { note = [UInt8](bytes) } }
            }
            f.dolbyOnly = note.map { PlayRules.dolbyOnly($0) } ?? ["dvh1", "dvhe"].contains(f.codec)
        }
        f.soundDecodes = !sound || soundDecodes
        return f
    }

    /// The tallest screen's height in pixels.
    private static var screen: Int {
        return NSScreen.screens.map { Int(($0.frame.height * $0.backingScaleFactor).rounded()) }.max() ?? 1080
    }

    /// The tallest picture to ask the Mac Studio for: the screen's own size, no taller than this Mac has kept up
    /// with ("maxHeight", lowered by `stepDown`).
    static var tallest: Int {
        _ = asItIs
        let fits = sizes.last(where: { $0 <= max(1080, screen) }) ?? 1080
        let kept = UserDefaults.standard.integer(forKey: "maxHeight")
        return kept >= 1080 ? min(fits, kept) : fits
    }

    /// This Mac dropped frames at [height]: the next size down from now on. False when there's none.
    static func stepDown(from height: Int) -> Bool {
        _ = asItIs
        guard let lower = sizes.last(where: { $0 < height }) else { return false }
        UserDefaults.standard.set(lower, forKey: "maxHeight")
        return true
    }

    static var words: String {
        return "video on the graphics card: H.264 \(h264 ? "yes" : "no"), HEVC \(hevc ? "yes" : "no"); screen \(screen) tall; asking for up to \(tallest)p"
    }
}

/// A film or episode, full screen, in Apple's player, straight from Google Drive. Where it got to is kept every ten
/// seconds and as it closes. Google's sign-in lasts an hour and is fixed in the film as it opens: the film gets a
/// new one before that's up (`renew`), and one that stops by itself anyway is opened again at the same place
/// (`broke`, `stand`).
final class PlayerWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let file: String, name: String, titleID: String
    private let view = AVPlayerView()
    private let player = AVPlayer()
    private var statusWatch: NSKeyValueObservation?
    /// The player starting, stopping, waiting for data or changing speed: a look just after says nothing of this
    /// Mac (`settled`). (Only the phone's Play and skips said so: the player's own controls and a wait for data
    /// didn't, and the first look after counted as a steady one.)
    private var playingWatch: [NSKeyValueObservation] = []
    private var ticker: Any?
    private var lastPos: Double
    private var reopens = 0
    private var placed = false
    /// Each open has its number: what comes back for one that another has overtaken (the menu picked twice, a
    /// second skip while the Mac Studio was still being asked) is let go. (It replaced the film that was playing.)
    private var opening = 0
    /// Bigger than 1080p. Played straight from Drive, at its full quality, whenever this Mac can (PlayRules); else as
    /// the Mac Studio's conversion, which begins at [offset] seconds into the film.
    private let big: Bool
    /// Asked of the Mac Studio, and why (said when the Mac Studio doesn't answer).
    private var useStudio: Bool
    private var studioWhy = ""
    /// This Mac plays it, only not as well as the Mac Studio's conversion would look (it didn't keep up, its colours
    /// come out wrong, or the family picked the Mac Studio): when the Mac Studio doesn't answer, it plays here.
    private var playsHere = false
    /// The Mac Studio was asked for this film and didn't answer: it isn't asked again while this window is open.
    private var studioGone = false
    private var viaStudio = false
    /// How tall a picture the Mac Studio was asked for, and how it's going: frames dropped as last counted, and how
    /// many looks in a row dropped too many.
    private var asked = 0
    private var droppedSeen = 0
    private var slowLooks = 0
    /// Straight from Drive: what the file holds (read once it opens), whether this Mac keeps up with it, when it last
    /// started or was moved (a look just after says nothing of this Mac), whether it has played here at all, and
    /// whether the log was told how it's going.
    private var film: PlayRules.Film?
    private var keepsUp = PlayRules.KeepsUp()
    private var settled = Date()
    /// The last look found it stopped, waiting, at another speed or not on a lit screen: the next one that finds it
    /// playing there is its start.
    private var halted = false
    /// Google asked again for the sign-in, running (`open`).
    private var asks = 0
    /// It couldn't be played and says so (`fail`): nothing is opened again behind that.
    private var gaveUp = false
    private var played = false
    private var toldHow = false
    /// The window is closing or closed: nothing is opened again from here on.
    private var closed = false
    /// What Google last said of this film when it wouldn't send a piece (DriveDoor), for the log and the message.
    private var driveSaid = ""
    /// When the Mac Studio was last lent a new Google sign-in for the film it converts (`Studio.lend`).
    private var lentAt = Date()
    /// A look every five seconds whether the film moves or not (`stand`): the ten-second one stops when the film does.
    private var standTimer: Timer?
    /// Where it was at the last such look, and since when it hasn't moved while it should be playing.
    private var stoodAt = -1.0
    private var stillSince: Date?
    /// How far into the film the player had read at the last look (`stand`).
    private var aheadSeen = 0.0
    /// It stopped by itself and is about to be opened again (`broke`): said once, opened once.
    private var mending = false
    /// The sound and the subtitles picked in the player, by name, kept for when the film is opened again.
    private var picked: [String: String] = [:]
    private var offset = 0.0
    private let durationMs: Double?

    /// Where the Mac Studio's converter answers (relay/relay.py there).
    static var studio: String { return UserDefaults.standard.string(forKey: "studio") ?? "Blakes-Mac-Studio.local" }

    init(file: String, name: String, titleID: String, from: Double) {
        self.file = file; self.name = name; self.titleID = titleID; lastPos = from
        let v = Library.shared.video(file)
        big = v.big
        let learned = Picture.learned
        if v.big && !Picture.direct4K {
            useStudio = true
            studioWhy = "films above 1080p are set to come from the Mac Studio"
        } else if v.big && learned.viaStudio(file) {
            useStudio = true
            playsHere = true
            studioWhy = learned.films[file] == "studio" ? "it was picked in the menu" : "this Mac didn't keep up with it"
        } else {
            useStudio = false
        }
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
        // (Not put on the run loop by hand: Updater.start says why.)
        standTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.stand() }
        // Opened by the family: Google is asked for it, whatever it said of it a few minutes ago.
        DriveDoor.shared.letGo(file)
        NotificationCenter.default.addObserver(self, selector: #selector(driveHeard(_:)), name: DriveDoor.heard, object: nil)
        // (At once when the change is made on the main thread, a click on the player's own Play: the ten-second
        // look that the same click brings comes after it.)
        let moved: () -> Void = { [weak self] in
            if Thread.isMainThread { self?.settled = Date() } else { DispatchQueue.main.async { self?.settled = Date() } }
        }
        playingWatch = [
            player.observe(\.timeControlStatus) { _, _ in moved() },
            player.observe(\.rate) { _, _ in moved() },
        ]
        NotificationCenter.default.addObserver(self, selector: #selector(ended), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        // (Its name written out, like CoreMedia's in `Core`: nothing new is asked of the system's libraries.)
        NotificationCenter.default.addObserver(self, selector: #selector(cutShort), name: Notification.Name("AVPlayerItemFailedToPlayToEndTimeNotification"), object: nil)
        open(at: from)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        if window?.styleMask.contains(.fullScreen) == false { window?.toggleFullScreen(nil) }
    }

    /// [paused]: put at its place and left paused (a skip in a paused film whose copy had to be opened again).
    private func open(at seconds: Double, paused: Bool = false) {
        guard !closed, !gaveUp else { return }
        opening += 1
        let mine = opening
        placed = false
        mending = false
        stillSince = nil
        // Where it will be: until it's there, that's where it is (`position`).
        lastPos = seconds
        settled = Date()
        // Signed in, and Google answers: said here when not, before anything is asked of Drive. (The Mac Studio is
        // handed this sign-in for the film it converts, so one with most of its hour left; a film played here
        // carries none: each piece of it is asked for with whatever is good then, DriveDoor.)
        Google.token(atLeast: 50 * 60) { [weak self] t in
            guard let self = self, !self.closed, mine == self.opening else { return }
            guard case .success(let token) = t else {
                // Still signed in, and Google couldn't be reached just now (the hour's sign-in ran out as the
                // connection dropped): asked again twice before the film is given up. (It ended at the first.)
                if Google.signedIn, self.asks < 2 {
                    self.asks += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        guard let self = self, !self.closed, mine == self.opening else { return }
                        self.open(at: seconds, paused: paused)
                    }
                    return
                }
                self.fail(Google.signedIn ? "Google couldn't be reached to sign in again. Check the internet connection, then try again."
                                          : "Not signed in to Google. Close this and sign in again.")
                return
            }
            self.asks = 0
            if self.useStudio {
                self.lentAt = Date()
                self.openViaStudio(at: seconds, token: token.text, mine: mine)
                return
            }
            // Never straight at Google: the player asks for "everything from here on" at every start, skip and try
            // again, and Google counts that against the film's daily allowance (DrivePieces).
            guard let url = DriveDoor.shared.url(for: self.file) else {
                self.fail("This Mac couldn’t open its own line for the film. Quit Woodruff Watch and open it again.")
                return
            }
            // (The door answers only requests that carry what it hands out here: DriveDoor says why.)
            self.place(AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": DriveDoor.shared.headers]),
                       from: seconds, paused: paused, mine: mine)
        }
    }

    /// The film from Drive, through this Mac's own line to it, takes the player, [seconds] in. [mine]: the open this
    /// is for (`opening`).
    private func place(_ asset: AVURLAsset, from seconds: Double, paused: Bool, mine: Int) {
        viaStudio = false
        offset = 0
        film = nil
        keepsUp = PlayRules.KeepsUp(counted: Picture.countsFrames)
        let item = AVPlayerItem(asset: asset)
        statusWatch = item.observe(\.status) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self, mine == self.opening else { return }
                self.changed(item, from: seconds)
            }
        }
        player.replaceCurrentItem(with: item)
        if paused { player.pause() } else { player.play() }
    }

    /// A film this Mac can't play itself, or doesn't keep up with: the Mac Studio fetches it, converts it with its
    /// video engine to the size this Mac asks for, and hands it on. [mine]: the open this is for (`opening`).
    private func openViaStudio(at seconds: Double, token: String, mine: Int) {
        Studio.sure { [weak self] host in
            guard let self = self, !self.closed, mine == self.opening else { return }
            guard let host = host else { self.studioFailed("didn't answer", at: seconds); return }
            self.openViaStudio(at: seconds, token: token, host: host, mine: mine)
        }
    }

    private func openViaStudio(at seconds: Double, token: String, host: String, mine: Int) {
        let base = "http://\(host):8790"
        let tall = Picture.tallest
        asked = tall
        droppedSeen = 0
        slowLooks = 0
        Log.tell("asking the Mac Studio for \(name) at up to \(tall)p: \(studioWhy) (\(Picture.words))")
        var r = URLRequest(url: URL(string: "\(base)/start?id=\(file)&from=\(Int(seconds))&max=\(tall)")!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 75
        URLSession.shared.dataTask(with: r) { [weak self] data, resp, err in
            DispatchQueue.main.async {
                guard let self = self, !self.closed else { return }
                // No answer at all: it may have moved or gone off, so it's looked for again next time.
                if resp == nil { Studio.forget() }
                // Overtaken by another open: whatever it answered is let go. (A conversion it started and nobody
                // plays is stopped by the Mac Studio itself, at the next film asked of it or ten minutes on.)
                guard mine == self.opening else { return }
                let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let path = j?["playlist"] as? String, let url = URL(string: base + path) else {
                    let why = (j?["error"] as? String) ?? err?.localizedDescription ?? "it didn't answer"
                    // Google told the Mac Studio it won't send the film today: said as that. (Played here
                    // instead, Google would only be asked once more, for the same answer.)
                    if (j?["word"] as? String) == DrivePieces.Word.limit.rawValue {
                        Log.tell("\(self.name): Google won't send it to the Mac Studio (\(why))")
                        self.fail(PlayerWindow.limitWords)
                        return
                    }
                    self.studioFailed("couldn't convert it (\(why))", at: seconds)
                    return
                }
                self.viaStudio = true
                self.offset = seconds
                let item = AVPlayerItem(url: url)
                self.statusWatch = item.observe(\.status) { [weak self] item, _ in
                    DispatchQueue.main.async {
                        guard let self = self, mine == self.opening else { return }
                        self.changed(item, from: 0)
                    }
                }
                self.player.replaceCurrentItem(with: item)
                self.player.play()
                // The Mac Studio fetches the film from here on: what this Mac kept of it is let go.
                DriveDoor.shared.shut(self.file)
            }
        }.resume()
    }

    /// The Mac Studio [why] (it "didn't answer", "couldn't convert it (…)"). A film this Mac plays, only not as
    /// well, plays here after all: that beats nothing while the Mac Studio is off. One it can't play says so.
    private func studioFailed(_ why: String, at seconds: Double) {
        studioGone = true
        if playsHere {
            Log.tell("the Mac Studio \(why) for \(name): playing it here after all")
            useStudio = false
            open(at: seconds)
            return
        }
        fail("This Mac can't play this film itself (\(studioWhy)), and the Mac Studio, which converts it, \(why). Make sure the Mac Studio is on, then try again.")
    }

    /// A big film has opened straight from Drive: what its file holds decides whether it stays here (PlayRules.way).
    /// False when it went to the Mac Studio instead, or can't be played at all.
    private func staysHere(_ item: AVPlayerItem, from seconds: Double) -> Bool {
        let f = Picture.film(item)
        film = f
        let watchable = f.pictureDecodes && f.soundDecodes
        if studioGone {
            // The Mac Studio was asked and didn't answer: here, as long as there's a picture and sound to be had.
            if watchable { return true }
            player.pause()
            fail("This Mac can't play this film itself (\(studioWhy)), and the Mac Studio, which converts it, didn't answer. Make sure the Mac Studio is on, then try again.")
            return false
        }
        let learned = Picture.learned
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let way = PlayRules.way(f, major: v.majorVersion, minor: v.minorVersion, slow: learned.slowKinds, chosen: learned.chosenDirect(file))
        guard case .studio(let why) = way else {
            Log.tell("playing \(name) straight from Drive: \(f.words)")
            return true
        }
        Log.tell("\(name) (\(f.words)) goes through the Mac Studio: \(why)")
        studioWhy = why
        playsHere = watchable
        useStudio = true
        player.pause()
        open(at: seconds)
        return false
    }

    private func changed(_ item: AVPlayerItem, from seconds: Double) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            settled = Date()
            if big, !viaStudio, film == nil, !staysHere(item, from: seconds) { return }
            guard !placed else { break }
            if !viaStudio { choose(item) }
            guard seconds > 5 else { placed = true; break }
            // It's at its place once the player has moved there, or ten seconds on if the player never says so.
            // (Counted as there the moment it was asked, a skip or a menu pick in that second took its place for
            // the film's start.)
            let mine = opening
            let there: () -> Void = { [weak self] in
                guard let self = self, mine == self.opening, !self.closed else { return }
                self.placed = true
            }
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 2, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 2, preferredTimescale: 600)) { _ in
                DispatchQueue.main.async(execute: there)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: there)
        case .failed:
            let e = item.error as NSError?
            broke(item, e, e?.localizedDescription ?? "no reason given")
        default: break
        }
    }

    /// The film stopped by itself: the player failed, gave up part-way, or stood still ([words]; [e]: the player's
    /// error, when it gave one). Opened again where it was with a new sign-in, a few times running; after that a film
    /// above 1080p goes to the Mac Studio, and any other says it can't be played.
    private func broke(_ item: AVPlayerItem, _ e: NSError?, _ words: String) {
        guard !mending, !closed, !gaveUp, item === player.currentItem else { return }
        let now = player.currentTime().seconds
        // (Before it's at its place the player counts from the film's start: where it was going is where it is.)
        let at = placed && now.isFinite && now > 1 ? offset + now : lastPos
        let here = big && !useStudio && !studioGone
        let logged = e.map { "\(words) [\($0.domain) \($0.code)]" } ?? words
        if !viaStudio, item.status == .readyToPlay { remember(item) }
        if here && !played && (reopens >= 1 || PlayRules.cantOpen(domain: e?.domain ?? "", code: e?.code ?? 0)) {
            // It never played here: macOS can't open it (an MKV, say), or it failed twice running.
            Log.tell("\(name) didn't open straight from Drive (\(logged)): asking the Mac Studio")
            studioWhy = "macOS here couldn't open it (\(words))"
            playsHere = false
            useStudio = true
            reopens = 0
            open(at: at)
        } else if reopens < 4 {
            // The hour's sign-in ran out, or the connection dropped: opened again where it was, a few times.
            // (A big film that had been playing here went to the Mac Studio at this point, an hour in.)
            reopens += 1
            mending = true
            Log.tell("\(name) stopped at \(PlayRules.clock(at)) (\(logged)): opening it again there, try \(reopens) of 4")
            Google.dropToken()
            let mine = opening
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                // Not when something else opened it meanwhile (the menu, a skip).
                guard let self = self, mine == self.opening else { return }
                self.open(at: at)
            }
        } else if here {
            Log.tell("\(name) kept stopping straight from Drive (\(logged)): asking the Mac Studio")
            studioWhy = "it kept stopping here (\(words))"
            playsHere = false
            useStudio = true
            reopens = 0
            open(at: at)
        } else {
            Log.tell("\(name) kept stopping (\(logged)): given up")
            fail(played || viaStudio ? "It kept stopping (\(words)). Check the internet connection, then try again."
                                     : "This video can't be played here (\(words)). Films in MKV, or with DTS or TrueHD sound, need a newer player.")
        }
    }

    /// Google won't send the film, and has said why (DriveDoor). Its daily limit, nobody signed in, the file gone:
    /// said to the family at once, and nothing more is asked of Google. (The player says none of it: it stood
    /// still, and every skip and try again asked Google once more.) Anything that passes by itself is left to the
    /// look for a film standing still, which opens it again a few times.
    @objc private func driveHeard(_ n: Notification) {
        guard !closed, !gaveUp, let u = n.userInfo, u["file"] as? String == file,
              let word = (u["word"] as? String).flatMap({ DrivePieces.Word(rawValue: $0) }) else { return }
        let said = (u["said"] as? String) ?? ""
        driveSaid = said
        Log.tell("\(name) at \(PlayRules.clock(position)): \(said)")
        switch word {
        case .limit:
            player.pause()
            tellAsked()
            fail(PlayerWindow.limitWords)
        case .signedOut:
            player.pause()
            fail("Not signed in to Google. Close this and sign in again.")
        case .gone:
            player.pause()
            fail("Google Drive doesn’t have this film any more.")
        case .busy, .refused, .offline: break
        }
    }

    /// What the family reads when Google's daily allowance for the film is used up (the TVs' words).
    static let limitWords = "Google Drive won’t send this film right now (its daily limit). It usually clears within a day."

    /// How much was asked of Google for this film since that was last said, into the log here and the Mac Studio's:
    /// what shows there that no request named more than a piece.
    private func tellAsked() {
        let t = DriveDoor.shared.tally(file)
        if t.asks > 0 { Log.tell("\(name): \(t.words)") }
    }

    /// The player gave up on the film part-way (its line to Drive failed): it says so here, not by failing.
    @objc private func cutShort(_ n: Notification) {
        guard let item = n.object as? AVPlayerItem else { return }
        let e = n.userInfo?["AVPlayerItemFailedToPlayToEndTimeErrorKey"] as? NSError
        DispatchQueue.main.async { [weak self] in
            guard let self = self, item === self.player.currentItem else { return }
            self.broke(item, e, "the player gave up part-way: \(e?.localizedDescription ?? "no reason given")")
        }
    }

    /// Every five seconds, whether the film moves or not: a player left waiting for a film that never comes doesn't
    /// fail, which was all that was looked for. It stands still and calls itself ready, and a skip goes nowhere.
    /// (What Google says when it won't send the film comes from DriveDoor, as it says it: `driveHeard`.)
    private func stand() {
        // The Mac Studio asks Google for the film it converts with the sign-in it was handed: a new one every ten
        // minutes, or a long film's would run out there.
        if viaStudio, !closed, !gaveUp, Date().timeIntervalSince(lentAt) >= 600 {
            lentAt = Date()
            Studio.lend(file)
        }
        guard !closed, !gaveUp, !mending, placed, let item = player.currentItem, item.status == .readyToPlay else {
            stillSince = nil
            return
        }
        let now = player.currentTime().seconds
        let pos = offset + (now.isFinite ? now : 0)
        let wants = player.rate > 0
        // While more of the film keeps coming in it isn't standing still, only slow to start (a slow line, just after
        // a skip): opened again, what had arrived would be thrown away. (Tried on the Mac Studio: a film whose line
        // dropped, or whose sign-in had run out, read no further at all.)
        let ahead = item.loadedTimeRanges.map { $0.timeRangeValue }.map { $0.start.seconds + $0.duration.seconds }.filter { $0.isFinite }.max() ?? 0
        let arriving = ahead > aheadSeen + 0.5
        aheadSeen = ahead
        if !wants || arriving || abs(pos - stoodAt) > 0.4 { stoodAt = pos; stillSince = nil } else if stillSince == nil { stillSince = Date() }
        let still = stillSince.map { Date().timeIntervalSince($0) } ?? 0
        switch PlayRules.stand(wants: wants, stillFor: still, signInLeft: nil, viaStudio: viaStudio) {
        case .fine, .renew: break
        case .reopen: broke(item, nil, "it stood still for \(PlayRules.whole(still)) seconds, \(said(item))")
        }
    }

    /// What the player says of a film that stopped, for the log: whether it's waiting and why, the last thing that
    /// went wrong on its line, and how its sign-in stood.
    private func said(_ item: AVPlayerItem) -> String {
        var parts: [String] = []
        switch player.timeControlStatus {
        case .waitingToPlayAtSpecifiedRate: parts.append("waiting" + (player.reasonForWaitingToPlay.map { " (\($0.rawValue))" } ?? ""))
        case .paused: parts.append("stopped")
        default: parts.append("playing")
        }
        if let e = item.errorLog()?.events.last {
            parts.append("last error \(e.errorDomain) \(e.errorStatusCode)" + (e.errorComment.map { ": \($0)" } ?? ""))
        }
        if !viaStudio, !driveSaid.isEmpty { parts.append(driveSaid) }
        return parts.joined(separator: ", ")
    }

    /// Sound, and subtitles (their names written out, as above).
    private static let choices = [AVMediaCharacteristic(rawValue: "AVMediaCharacteristicAudible"), AVMediaCharacteristic(rawValue: "AVMediaCharacteristicLegible")]

    /// What [item]'s file offers to pick from for [c] (nil until the player has read it: never waited for here).
    private func group(_ item: AVPlayerItem, _ c: AVMediaCharacteristic) -> AVMediaSelectionGroup? {
        guard item.asset.statusOfValue(forKey: "availableMediaCharacteristicsWithMediaSelectionOptions", error: nil) == .loaded else { return nil }
        return item.asset.mediaSelectionGroup(forMediaCharacteristic: c)
    }

    /// The sound and the subtitles picked in [item], by name (none: ""), for the copy that takes its place.
    private func remember(_ item: AVPlayerItem) {
        for c in PlayerWindow.choices {
            guard let g = group(item, c) else { continue }
            picked[c.rawValue] = item.currentMediaSelection.selectedMediaOption(in: g)?.displayName ?? ""
        }
    }

    /// Picked again in a copy opened straight from Drive. (Left to the player, a film that gets a new sign-in each
    /// hour would lose its subtitles each hour.)
    private func choose(_ item: AVPlayerItem) {
        for c in PlayerWindow.choices {
            guard let want = picked[c.rawValue], let g = group(item, c) else { continue }
            if want.isEmpty {
                if g.allowsEmptySelection { item.select(nil, in: g) }
            } else if let o = g.options.first(where: { $0.displayName == want }) {
                item.select(o, in: g)
            }
        }
    }

    private func keep() {
        guard let item = player.currentItem, placed else { return }
        let pos = offset + player.currentTime().seconds
        let dur = durationMs.map { $0 / 1000 } ?? item.duration.seconds
        guard pos.isFinite, pos > 0 else { return }
        lastPos = pos
        Progress.save(file, pos: pos, dur: dur, titleID: titleID, label: name)
        // Playing steadily for a while since it was opened or moved: what stopped it before is behind it. (Counted
        // from nothing as soon as a reopened film was put back at its place, one that failed every time was opened
        // again without end.)
        if player.rate > 0, player.timeControlStatus == .playing, Date().timeIntervalSince(settled) >= 8 {
            reopens = 0
            if !viaStudio { played = true }
        }
        watchFrames(item, at: pos)
        watchHere(item, at: pos)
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
        Log.tell("\(name) at \(asked)p dropped \(dropped) frames in ten seconds, twice: down to \(Picture.tallest)p from now on")
        slowLooks = 0
        player.pause()
        open(at: pos)
    }

    /// A big film playing straight from Drive, looked at every ten seconds: how many of its frames a second reach
    /// the screen. Under four fifths of them three looks running, while it plays steadily, and this Mac doesn't keep
    /// up with it (PlayRules.KeepsUp): the Mac Studio converts it from where it is, and it's remembered for the film,
    /// and for its kind once a second film of the kind goes the same way (none at all: for the film alone). Not when
    /// the family picked "here" for it.
    private func watchHere(_ item: AVPlayerItem, at pos: Double) {
        guard big, !viaStudio, !closed, let film = film else { return }
        let count = Double(item.tracks.first(where: { $0.isEnabled && Picture.assetTrack($0)?.mediaType == .video })?.currentVideoFrameRate ?? 0)
        let shown = count.isFinite && count > 0 ? count : 0
        let playing = player.rate == 1 && player.timeControlStatus == .playing
        // A screen that's dark or locked (the phone does both) shows no frames, whatever this Mac could do: nothing
        // is judged then, nor in the first seconds after.
        let seen = window?.occlusionState.contains(.visible) == true && !Display.dark && !Power.locked
        if !(playing && seen) { halted = true } else if halted { halted = false; settled = Date() }
        let since = Date().timeIntervalSince(settled)
        let steady = playing && seen && since >= 15
        let slow = keepsUp.look(shown: shown, rate: film.rate, steady: steady)
        if keepsUp.counted, !Picture.countsFrames { Picture.countsFrames = true }
        let of = "\(PlayRules.whole(shown)) of its \(PlayRules.whole(film.rate)) frames a second"
        if steady, !toldHow, since >= 60 {
            toldHow = true
            Log.tell(shown > 0 ? "\(name) (\(film.kind)) shows \(of) here"
                : keepsUp.counted ? "\(name) (\(film.kind)) shows no picture here just now"
                : "\(name) (\(film.kind)): this macOS doesn't count the frames it shows, so whether it keeps up isn't known")
        }
        guard slow, !studioGone, !Picture.learned.chosenDirect(file) else { return }
        // No frames at all may be this one file: the film is remembered, and nothing is counted against its kind.
        let still = shown == 0
        var learned = Picture.learned
        learned.noteSlow(film: file, kind: still ? nil : film.kind)
        Picture.learned = learned
        Log.tell(still ? "\(name) (\(film.kind)) showed no picture here for half a minute. The Mac Studio converts it from here."
                       : "\(name) (\(film.kind)) didn't keep up here: \(of) for half a minute. The Mac Studio converts it from here.")
        studioWhy = "this Mac didn't keep up with it"
        playsHere = true
        useStudio = true
        player.pause()
        open(at: pos)
    }

    @objc private func ended(_ n: Notification) {
        guard (n.object as? AVPlayerItem) === player.currentItem else { return }
        guard viaStudio else { finished(); return }
        // The Mac Studio's conversion ends where the film does, and also where Google stopped sending it the film:
        // the Mac Studio is asked which. (Taken for the film's end, it closed with nothing said and lost its place.)
        let at = position
        Studio.why(file) { [weak self] word, said in
            guard let self = self, !self.closed, !self.gaveUp else { return }
            guard let word = word else { self.finished(); return }
            Log.tell("\(self.name) stopped at \(PlayRules.clock(at)): Google stopped sending it to the Mac Studio (\(said))")
            self.fail(word == .limit ? PlayerWindow.limitWords
                                     : "The Mac Studio couldn’t go on converting this film (\(said)). Try again in a little while.")
        }
    }

    /// The film played to its end: its place is forgotten, and its window closes.
    private func finished() {
        Progress.forget(file)
        placed = false
        close()
    }

    private func fail(_ words: String) {
        gaveUp = true
        guard let w = window else { return }
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
        let a = NSAlert()
        a.messageText = "Can't Play \(name)"
        a.informativeText = words
        a.beginSheetModal(for: w) { [weak self] _ in self?.close() }
    }

    // MARK: The menu's "Play Through the Mac Studio" (main.swift)

    /// A film above 1080p: it can come either way.
    var eitherWay: Bool { return big && !closed }
    /// It's the Mac Studio's conversion now, or about to be.
    var throughStudio: Bool { return useStudio }

    /// The family picks the other way for this film, from where it is. It's kept for the film (PlayRules.Learned):
    /// picked for here, it stays here however it goes; picked for the Mac Studio, it's asked for from its start.
    func switchWay() {
        guard eitherWay else { return }
        let pos = position
        var learned = Picture.learned
        learned.choose(film: file, studio: !useStudio)
        Picture.learned = learned
        Log.tell("\(name): picked in the menu to play \(useStudio ? "straight from Drive" : "through the Mac Studio")")
        if useStudio {
            useStudio = false
        } else {
            useStudio = true
            studioWhy = "it was picked in the menu"
            playsHere = film.map { $0.pictureDecodes && $0.soundDecodes } ?? true
        }
        studioGone = false
        reopens = 0
        player.pause()
        if pos.isFinite, pos > 0 { lastPos = pos }
        open(at: lastPos)
    }

    // MARK: For the phone remote (Remote.swift)

    /// Where it is in the film, in seconds from its start.
    var position: Double {
        // Being opened, or put at its place: where it will be.
        guard placed else { return lastPos }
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

    func togglePlay() {
        if player.rate > 0 { player.pause() } else { settled = Date(); player.play() }
    }

    /// To [target] seconds into the film. The Mac Studio's conversion only reaches so far: past it (or before where
    /// it began), it's started again from there.
    func seek(to target: Double) {
        let t = max(0, length > 0 ? min(target, length - 2) : target)
        // Still being opened or put at its place: opened at the new place instead. (A second skip while the Mac
        // Studio was asked counted from where the film had been, so two made one.)
        guard placed else { open(at: t); return }
        // Standing still: a skip inside a player that waits for a film that isn't coming goes nowhere. Opened again
        // at the new place instead.
        if !viaStudio {
            let still = stillSince.map { Date().timeIntervalSince($0) } ?? 0
            if PlayRules.skipReopens(signInLeft: nil, stillFor: still) {
                if let item = player.currentItem, item.status == .readyToPlay { remember(item) }
                open(at: t, paused: player.rate == 0)
                return
            }
        }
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
        settled = Date()
        player.seek(to: CMTime(seconds: local, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    func windowWillClose(_ notification: Notification) {
        closed = true
        keep()
        player.pause()
        tellAsked()
        if let t = ticker { player.removeTimeObserver(t) }
        ticker = nil
        standTimer?.invalidate()
        standTimer = nil
        statusWatch = nil
        playingWatch = []
        NotificationCenter.default.removeObserver(self)
        player.replaceCurrentItem(with: nil)
        // Nothing of the film is kept, and what was on its way from Google is let go.
        DriveDoor.shared.shut(file)
        onClose?()
    }
}
