import AppKit

/// Lets clicks through where it has nothing of its own (the floating bar over the page).
final class PassThrough: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }
}

/// The search box's magnifier, drawn (the same on every macOS).
final class Magnifier: NSView {
    override var isFlipped: Bool { return true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 1, alpha: 0.6).setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 9, height: 9))
        ring.lineWidth = 1.6
        ring.stroke()
        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 9.2, y: 9.2))
        handle.line(to: NSPoint(x: 13, y: 13))
        handle.lineWidth = 1.8
        handle.lineCapStyle = .round
        handle.stroke()
    }
}

/// A title's page in a card in the middle of the window, the page behind it dimmed. A click outside it, Esc or its
/// close button puts it away.
final class DetailCard: FlippedView {
    /// The card that's open (none: nil). What's under it rests while it's up: no poster there lights up or takes a
    /// click (`FlippedView.underCard`).
    static weak var current: DetailCard?
    let page: DetailPage
    var onClose: (() -> Void)?
    private let card = SolidView()
    private let scroll = NSScrollView()
    private let close = NSButton()

    /// The card itself: clicks in it stay in it (not taken as a click outside).
    final class SolidView: FlippedView {
        override func mouseDown(with event: NSEvent) {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    }

    init(_ page: DetailPage) {
        self.page = page
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.6).cgColor
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        card.layer?.backgroundColor = Look.deep.cgColor
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor
        addSubview(card)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = page
        card.addSubview(scroll)
        close.isBordered = false
        close.wantsLayer = true
        close.layer?.cornerRadius = 16
        close.layer?.backgroundColor = Look.deep.withAlphaComponent(0.7).cgColor
        close.attributedTitle = NSAttributedString(string: "✕", attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14, weight: .semibold)])
        close.target = self
        close.action = #selector(closeNow)
        card.addSubview(close)
        page.onResize = { [weak self] in self?.needsLayout = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func closeNow() { onClose?() }
    override func mouseDown(with event: NSEvent) { onClose?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override var acceptsFirstResponder: Bool { return true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    /// Esc closes it; Return, Enter or Space is its Play (the card's first button), so it plays without the pointer.
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onClose?()
        case 36, 76, 49: page.pressMain()
        default: super.keyDown(with: event)
        }
    }
    /// The whole window is the card's while it's up: the wheel doesn't move the page under it, and the pointer is
    /// the arrow over the dimmed page (a poster under it had left the hand).
    override func scrollWheel(with event: NSEvent) {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        NSCursor.arrow.set()
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    override func layout() {
        super.layout()
        let w = min(900, bounds.width - 80)
        let h = min(bounds.height - 80, page.height(for: w))
        card.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
        scroll.frame = card.bounds
        page.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(page.height(for: w), scroll.contentSize.height))
        page.needsLayout = true
        close.frame = NSRect(x: w - 48, y: 16, width: 32, height: 32)
    }
}

/// The one window: the page, and floating over its top the Movies | TV Shows switch and the search box.
final class MainWindow: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let bar = PassThrough()
    private let search = NSTextField()
    private let magnifier = Magnifier()
    private let clear = NSButton()
    private let searchPill = FlippedView()
    private let picker = FlippedView()
    private let scroll = NSScrollView()
    private let movies = NSButton(), shows = NSButton()
    private let back = NSButton()
    private let status = Look.label("", size: 13, color: Look.dim)
    private var kind = UserDefaults.standard.string(forKey: "tab") ?? "movie"
    private var page: Page?
    private var stack: [Page] = []   // pages opened over a section, for Back
    private var player: PlayerWindow?
    private var card: DetailCard?
    /// The library changed while a card was up: the page under it is made again once the card closes. (Made again
    /// under the card, its new posters were drawn over the card and took the pointer: Play couldn't be clicked.)
    private var stale = false
    /// A film is open (the updater waits for it to close).
    var playing: Bool { return player != nil }
    /// The film open now, for the phone remote.
    var playerWindow: PlayerWindow? { return player }

    // MARK: For the phone remote (Remote.swift)

    /// A film plays straight away; a show's card opens (the phone picks the episode with playFile).
    func remotePlay(_ titleID: String) {
        guard let t = Library.shared.title(titleID) else { return }
        playTitle(t)
    }
    func remotePlayFile(_ file: String, name: String, titleID: String, from: Double?) {
        play(file, name: name, titleID: titleID, from: from)
    }
    func remoteOpen(_ titleID: String) {
        guard let t = Library.shared.title(titleID) else { return }
        window?.makeKeyAndOrderFront(nil)
        open(t)
    }
    func remoteClosePlayer() { player?.close() }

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
        // The search box mustn't take the focus by itself as the window opens.
        w.initialFirstResponder = nil
        DispatchQueue.main.async { w.makeFirstResponder(nil) }
    }

    private var clickWatch: Any?

    private func build() {
        // A click anywhere but the search box takes the typing out of it.
        clickWatch = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self = self, e.window === self.window, self.search.currentEditor() != nil else { return e }
            let p = self.searchPill.convert(e.locationInWindow, from: nil)
            if !self.searchPill.bounds.contains(p) { self.leaveSearch() }
            return e
        }
        guard let content = window?.contentView else { return }
        // One tree of layers for the whole window, so what's added last is on top, always. (Left to macOS, the
        // posters had layers of their own among plain views, and High Sierra drew newer ones over the card.)
        content.wantsLayer = true
        let backdrop = Backdrop(frame: content.bounds)
        backdrop.autoresizingMask = [.width, .height]
        content.addSubview(backdrop)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // (Otherwise macOS keeps the title bar's height clear above the page: a strip across the top.)
        scroll.automaticallyAdjustsContentInsets = false
        content.addSubview(scroll)

        // No bar: the switch and the search box float over the page.
        content.addSubview(bar)
        let lift = NSShadow()
        lift.shadowBlurRadius = 10
        lift.shadowOffset = NSSize(width: 0, height: -2)
        lift.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.5)
        // Movies | TV Shows: one capsule, the chosen half filled.
        // The search box sits in the same capsule as the switch.
        for pill in [picker, searchPill] {
            pill.wantsLayer = true
            pill.shadow = lift
            pill.layer?.cornerRadius = 16
            pill.layer?.backgroundColor = Look.deep.withAlphaComponent(0.55).cgColor
            pill.layer?.borderWidth = 1
            pill.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.14).cgColor
            bar.addSubview(pill)
        }
        search.placeholderAttributedString = NSAttributedString(string: "Search movies and shows", attributes: [
            .foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.5), .font: NSFont.systemFont(ofSize: 14)])
        search.font = NSFont.systemFont(ofSize: 14)
        search.delegate = self
        search.cell?.usesSingleLineMode = true
        search.cell?.isScrollable = true
        search.isBezeled = false
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.textColor = NSColor.white
        searchPill.addSubview(search)
        searchPill.addSubview(magnifier)
        clear.isBordered = false
        clear.attributedTitle = NSAttributedString(string: "✕", attributes: [.foregroundColor: NSColor(calibratedWhite: 1, alpha: 0.6), .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        clear.target = self
        clear.action = #selector(clearSearch)
        clear.isHidden = true
        searchPill.addSubview(clear)
        status.shadow = lift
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
            Remote.libraryChanged()
            guard let self = self, self.stack.isEmpty else { return }
            if self.card != nil { self.stale = true; return }
            if let s = self.page as? SearchPage { self.setPage(SearchPage(s.query, open: { [weak self] t in self?.open(t) }), showsBar: true) }
            else { self.openSection(self.kind, keepScroll: true) }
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

    @objc private func showMovies() { search.stringValue = ""; clear.isHidden = true; openSection("movie", keepScroll: false) }
    @objc private func showShows() { search.stringValue = ""; clear.isHidden = true; openSection("show", keepScroll: false) }
    @objc private func clearSearch() { search.stringValue = ""; searched() }

    /// Out of the search box (a click elsewhere, Esc): the typing's over, and the phone's keyboard goes with it.
    private func leaveSearch() {
        if search.currentEditor() != nil { window?.makeFirstResponder(nil) }
    }

    func controlTextDidChange(_ obj: Notification) { searched() }
    /// Esc empties the box.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        clearSearch()
        leaveSearch()
        return true
    }

    /// Each letter typed shows what matches; an empty box goes back to the section.
    @objc private func searched() {
        let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        clear.isHidden = search.stringValue.isEmpty
        if q.isEmpty { openSection(kind, keepScroll: false); return }
        stack = []
        setPage(SearchPage(q, open: { [weak self] t in self?.open(t) }), showsBar: true)
    }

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
    func checkSearch(_ q: String) { search.stringValue = q; searched() }

    /// A title's card over the page.
    private func open(_ t: Title, animated: Bool = true) {
        let old = card
        let c = DetailCard(DetailPage(t, play: { [weak self] file, name, from in self?.play(file, name: name, titleID: t.id, from: from) }))
        c.onClose = { [weak self] in self?.closeCard() }
        guard let content = window?.contentView else { return }
        c.frame = content.bounds
        c.autoresizingMask = [.width, .height]
        // Above everything in the window, whatever was added since the last card.
        content.addSubview(c, positioned: .above, relativeTo: nil)
        card = c
        DetailCard.current = c
        old?.removeFromSuperview()
        window?.makeFirstResponder(c)
        if animated && old == nil {
            c.alphaValue = 0
            NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.18; c.animator().alphaValue = 1 }, completionHandler: nil)
        }
    }

    private func closeCard() {
        guard let c = card else { return }
        card = nil
        DetailCard.current = nil
        if stale {
            stale = false
            if let s = page as? SearchPage { setPage(SearchPage(s.query, open: { [weak self] t in self?.open(t) }), showsBar: true) }
            else { openSection(kind, keepScroll: true) }
        }
        NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.15; c.animator().alphaValue = 0 },
                                             completionHandler: { c.removeFromSuperview() })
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
        // Nothing has the typing focus unless someone clicked into the search (the phone's keyboard follows it).
        // (A card that's up keeps the keys: Esc and Return are its own.)
        if !(p is SearchPage) { window?.makeFirstResponder(card) }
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
        Page.viewport = content.bounds.height
        p.frame = NSRect(x: 0, y: 0, width: w, height: max(p.height(for: w), scroll.contentSize.height))
        p.needsLayout = true
        let barHeight: CGFloat = 60
        bar.frame = NSRect(x: 0, y: content.bounds.height - barHeight, width: content.bounds.width, height: barHeight)
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }

    private func layoutBar() {
        let inDetail = !stack.isEmpty
        back.isHidden = !inDetail
        back.frame = NSRect(x: 84, y: 16, width: 90, height: 28)
        var x: CGFloat = 2
        for (b, k) in [(movies, "movie"), (shows, "show")] {
            let on = k == kind && !(page is SearchPage)
            let centred = NSMutableParagraphStyle()
            centred.alignment = .center
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .foregroundColor: on ? Look.deep : NSColor.white,
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .paragraphStyle: centred])
            b.alignment = .center
            b.layer?.backgroundColor = (on ? NSColor(calibratedWhite: 1, alpha: 0.92) : NSColor.clear).cgColor
            b.frame = NSRect(x: x, y: 2, width: 120, height: 28)
            x += 120
        }
        picker.frame = NSRect(x: (bar.bounds.width - 244) / 2, y: 14, width: 244, height: 32)
        let searchWidth = min(244, max(160, (bar.bounds.width - 244) / 2 - 48))
        searchPill.frame = NSRect(x: bar.bounds.width - 24 - searchWidth, y: 14, width: searchWidth, height: 32)
        magnifier.frame = NSRect(x: 12, y: 9, width: 15, height: 15)
        search.frame = NSRect(x: 34, y: 7, width: searchWidth - 34 - 30, height: 18)
        clear.frame = NSRect(x: searchWidth - 30, y: 4, width: 24, height: 24)
        // "Updating…": at the left, after Back when there is one.
        let left: CGFloat = inDetail ? 184 : 84
        status.frame = NSRect(x: left, y: 21, width: max(0, picker.frame.minX - left - 16), height: 20)
        status.alignment = .left
    }

    func windowDidResize(_ notification: Notification) { relayout(); layoutBar() }

    // MARK: Playing

    private func play(_ file: String, name: String, titleID: String, from: Double?) {
        player?.close()
        let start = from ?? Progress.spot(file)?.pos ?? 0
        let p = PlayerWindow(file: file, name: name, titleID: titleID, from: start)
        p.onClose = { [weak self] in
            self?.player = nil
            // A newer build that waited for the film goes in now, not at the next look.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Updater.look(force: true) }
            // Continue Watching and the bars show where it got to.
            if let self = self {
                if let s = self.page as? SearchPage { self.setPage(SearchPage(s.query, open: { [weak self] t in self?.open(t) }), showsBar: true) }
                else { self.openSection(self.kind, keepScroll: true) }
                if let c = self.card, let t = Library.shared.title(c.page.titleID) { self.open(t, animated: false) }
            }
        }
        player = p
        p.showWindow(nil)
    }
}

/// First run: the app's emblem and name, and Sign in with Google. (The keys come built into the app; only when they
/// don't is there a field for the client secret.)
final class SetupPage: Page {
    private let secret = NSSecureTextField()
    private let go = PageButton("Sign in with Google", main: true)
    private let note: NSTextField
    private let box = FlippedView()

    init(onDone: @escaping () -> Void) {
        note = Look.wrapping("", size: 14, color: Look.dim)
        note.alignment = .center
        super.init(frame: .zero)
        let logo = NSImageView()
        logo.image = Bundle.main.image(forResource: "emblem")
        logo.imageScaling = .scaleProportionallyUpOrDown
        let name = Look.label("Woodruff Watch", size: 30, weight: .bold)
        [logo, name, go, note].forEach { box.addSubview($0) }
        logo.frame = NSRect(x: 0, y: 0, width: 64, height: 64)
        name.frame = NSRect(x: 76, y: 13, width: 300, height: 38)
        var y: CGFloat = 92
        let needsSecret = Google.secret == nil
        if needsSecret {
            secret.placeholderString = "Google client secret"
            secret.font = NSFont.systemFont(ofSize: 15)
            secret.frame = NSRect(x: 0, y: y, width: 340, height: 26)
            box.addSubview(secret)
            y += 42
        }
        go.frame = NSRect(x: 0, y: y, width: 340, height: 44)
        note.frame = NSRect(x: 0, y: y + 60, width: 340, height: 60)
        addSubview(box)
        go.onClick = { [weak self] in
            guard let self = self else { return }
            if needsSecret {
                let s = self.secret.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !s.isEmpty else { self.note.stringValue = "Type in the client secret first."; return }
                Google.keepSecret(s)
            }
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
        box.frame = NSRect(x: max(24, (bounds.width - 340) / 2), y: max(40, (bounds.height - 260) / 2), width: 340, height: 260)
    }
}
