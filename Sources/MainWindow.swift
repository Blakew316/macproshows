import AppKit

/// The one window: a bar across the top (Movies · TV Shows), and the page under it.
final class MainWindow: NSWindowController, NSWindowDelegate {
    private let bar = FlippedView()
    private let picker = FlippedView()
    private let scroll = NSScrollView()
    private let movies = NSButton(), shows = NSButton()
    private let back = NSButton()
    private let status = Look.label("", size: 13, color: Look.dim)
    private var kind = UserDefaults.standard.string(forKey: "tab") ?? "movie"
    private var page: Page?
    private var stack: [Page] = []   // pages opened over a section, for Back
    private var player: PlayerWindow?

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Woodruff Watch"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .vibrantDark)
        w.backgroundColor = Look.background
        w.minSize = NSSize(width: 820, height: 560)
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.setFrameAutosaveName("ShowsWindow")
        self.init(window: w)
        w.delegate = self
        build()
    }

    private func build() {
        guard let content = window?.contentView else { return }
        let backdrop = Backdrop(frame: content.bounds)
        backdrop.autoresizingMask = [.width, .height]
        content.addSubview(backdrop)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        content.addSubview(scroll)

        bar.wantsLayer = true
        bar.layer?.backgroundColor = Look.deep.withAlphaComponent(0.72).cgColor
        content.addSubview(bar)
        // The app's emblem and "Watch", as the Woodruff app's bar has them.
        let emblem = NSImageView(frame: NSRect(x: 84, y: 14, width: 32, height: 32))
        emblem.image = Bundle.main.image(forResource: "emblem")
        emblem.imageScaling = .scaleProportionallyUpOrDown
        bar.addSubview(emblem)
        let logo = Look.label("Watch", size: 20, weight: .bold)
        logo.frame = NSRect(x: 124, y: 18, width: 90, height: 26)
        bar.addSubview(logo)
        // Movies | TV Shows: one capsule, the chosen half filled.
        picker.wantsLayer = true
        picker.layer?.cornerRadius = 16
        picker.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor
        bar.addSubview(picker)
        for (b, title, sel) in [(movies, "Movies", #selector(showMovies)), (shows, "TV Shows", #selector(showShows))] {
            b.title = title
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 14
            b.target = self
            b.action = sel
            picker.addSubview(b)
        }
        back.isBordered = false
        back.attributedTitle = NSAttributedString(string: "‹  Back", attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 16, weight: .semibold)])
        back.target = self
        back.action = #selector(goBack)
        bar.addSubview(back)
        bar.addSubview(status)

        Library.shared.onChange = { [weak self] in
            guard let self = self, self.stack.isEmpty else { return }
            self.openSection(self.kind, keepScroll: true)
        }
        start()
    }

    /// Signed in: the library (as kept, then read again). Not yet: the setup page.
    func start() {
        guard Google.signedIn || Check.on else { setPage(SetupPage(onDone: { [weak self] in self?.start() }), showsBar: false); return }
        openSection(kind, keepScroll: false)
        refresh()
    }

    @objc func refresh() {
        status.stringValue = "Updating…"
        layoutBar()
        Library.shared.refresh { [weak self] problem in
            self?.status.stringValue = problem ?? ""
            self?.layoutBar()
            if problem != nil, !Google.signedIn { self?.start() }
        }
    }

    @objc private func showMovies() { openSection("movie", keepScroll: false) }
    @objc private func showShows() { openSection("show", keepScroll: false) }

    private func openSection(_ k: String, keepScroll: Bool) {
        kind = k
        UserDefaults.standard.set(k, forKey: "tab")
        stack = []
        let y = scroll.contentView.bounds.origin.y
        setPage(BrowsePage(kind: k, open: { [weak self] t in self?.open(t) }, play: { [weak self] t in self?.playTitle(t) }), showsBar: true)
        if keepScroll { scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView) }
    }

    /// The film check's steps (`Check`).
    func checkOpenFirst(_ kind: String) {
        openSection(kind, keepScroll: false)
        if let t = (kind == "movie" ? Library.shared.movies : Library.shared.shows).first { open(t) }
    }
    func checkSection(_ kind: String) { openSection(kind, keepScroll: false) }

    private func open(_ t: Title) {
        if let p = page { stack.append(p) }
        setPage(DetailPage(t, play: { [weak self] file, name, from in self?.play(file, name: name, titleID: t.id, from: from) }), showsBar: true)
    }

    /// Play from the banner: a film straight away, a show's page (to pick the episode).
    private func playTitle(_ t: Title) {
        if t.kind == "movie", let f = t.file { play(f, name: t.title, titleID: t.id, from: nil) } else { open(t) }
    }

    @objc private func goBack() {
        guard let p = stack.popLast() else { return }
        setPage(p, showsBar: true)
    }

    private func setPage(_ p: Page, showsBar: Bool) {
        page = p
        bar.isHidden = !showsBar
        scroll.documentView = p
        relayout()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        layoutBar()
    }

    func relayout() {
        guard let content = window?.contentView, let p = page else { return }
        scroll.frame = content.bounds
        let w = scroll.contentSize.width
        p.frame = NSRect(x: 0, y: 0, width: w, height: max(p.height(for: w), scroll.contentSize.height))
        p.needsLayout = true
        let barHeight: CGFloat = 60
        bar.frame = NSRect(x: 0, y: content.bounds.height - barHeight, width: content.bounds.width, height: barHeight)
        scroll.contentInsets = NSEdgeInsets(top: bar.isHidden ? 0 : barHeight, left: 0, bottom: 0, right: 0)
    }

    private func layoutBar() {
        let inDetail = !stack.isEmpty
        back.isHidden = !inDetail
        back.frame = NSRect(x: 220, y: 16, width: 90, height: 28)
        var x: CGFloat = 2
        for (b, k) in [(movies, "movie"), (shows, "show")] {
            let on = k == kind
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .foregroundColor: on ? Look.deep : NSColor.white,
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold)])
            b.layer?.backgroundColor = (on ? NSColor(calibratedWhite: 1, alpha: 0.92) : NSColor.clear).cgColor
            b.frame = NSRect(x: x, y: 2, width: 120, height: 28)
            x += 120
        }
        picker.frame = NSRect(x: (bar.bounds.width - 244) / 2, y: 14, width: 244, height: 32)
        status.frame = NSRect(x: bar.bounds.width - 460, y: 20, width: 440, height: 20)
        status.alignment = .right
    }

    func windowDidResize(_ notification: Notification) { relayout(); layoutBar() }

    // MARK: Playing

    private func play(_ file: String, name: String, titleID: String, from: Double?) {
        player?.close()
        let start = from ?? Progress.spot(file)?.pos ?? 0
        let p = PlayerWindow(file: file, name: name, titleID: titleID, from: start)
        p.onClose = { [weak self] in
            self?.player = nil
            // Continue Watching and the bars show where it got to.
            if let self = self {
                if self.stack.isEmpty { self.openSection(self.kind, keepScroll: true) }
                else if let t = Library.shared.title(titleID) {
                    self.setPage(DetailPage(t, play: { [weak self] f, n, s in self?.play(f, name: n, titleID: t.id, from: s) }), showsBar: true)
                }
            }
        }
        player = p
        p.showWindow(nil)
    }
}

/// First run: the Google client secret (and an optional TMDB key for posters), then Google's sign-in.
final class SetupPage: Page {
    private let secret = NSSecureTextField()
    private let tmdb = NSTextField()
    private let go = PageButton("Sign in with Google", main: true)
    private let note: NSTextField
    private let box = FlippedView()

    init(onDone: @escaping () -> Void) {
        note = Look.wrapping("", size: 14, color: Look.dim)
        super.init(frame: .zero)
        let logo = NSImageView()
        logo.image = Bundle.main.image(forResource: "emblem")
        logo.imageScaling = .scaleProportionallyUpOrDown
        let name = Look.label("Woodruff Watch", size: 30, weight: .bold)
        name.frame = NSRect(x: 76, y: 14, width: 400, height: 38)
        box.addSubview(name)
        let intro = Look.wrapping("Your Movies and TV Shows from Google Drive. Type in the app's Google client secret once (from Google Cloud Console, Credentials, the Desktop app client made for this Mac), and, if you have one, a TMDB key for posters.", size: 15, color: Look.text)
        secret.placeholderString = "Google client secret"
        secret.stringValue = Google.secret ?? ""
        tmdb.placeholderString = "TMDB key or read token (optional, for posters)"
        tmdb.stringValue = TMDB.key ?? ""
        for f in [secret, tmdb] as [NSTextField] { f.font = NSFont.systemFont(ofSize: 15); f.focusRingType = .none }
        [logo, intro, secret, tmdb, go, note].forEach { box.addSubview($0) }
        logo.frame = NSRect(x: 0, y: 0, width: 64, height: 64)
        intro.frame = NSRect(x: 0, y: 80, width: 480, height: 80)
        secret.frame = NSRect(x: 0, y: 176, width: 480, height: 26)
        tmdb.frame = NSRect(x: 0, y: 214, width: 480, height: 26)
        go.frame = NSRect(x: 0, y: 262, width: 220, height: 40)
        note.frame = NSRect(x: 0, y: 316, width: 480, height: 80)
        addSubview(box)
        go.onClick = { [weak self] in
            guard let self = self else { return }
            let s = self.secret.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { self.note.stringValue = "Type in the client secret first."; return }
            Keychain.set(s, for: "google.secret")
            Keychain.set(self.tmdb.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "tmdb.key")
            self.note.stringValue = "Sign in in the browser window that opened, then come back here."
            Google.signIn { error in
                if let e = error { self.note.stringValue = e.localizedDescription } else { onDone() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func height(for width: CGFloat) -> CGFloat { return 600 }
    override func layout() {
        super.layout()
        box.frame = NSRect(x: max(24, (bounds.width - 480) / 2), y: 120, width: 480, height: 420)
    }
}
