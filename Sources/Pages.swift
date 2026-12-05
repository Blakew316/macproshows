import AppKit

/// A page in the window's scrolling area that lays itself out to the window's width.
class Page: FlippedView {
    /// The window's visible height, for parts sized to it (the banner).
    static var viewport: CGFloat = 800
    /// How tall the page is at [width].
    func height(for width: CGFloat) -> CGFloat { return 0 }
}

/// The Movies page or the TV Shows page: a featured title, then Continue Watching, Recently Added, and everything A–Z.
final class BrowsePage: Page {
    /// The banner's titles for each section, kept while the app runs, and where it had got to.
    static var featured: [String: [String]] = [:]
    static var heroAt: [String: Int] = [:]
    private var parts: [(NSView, (CGFloat) -> CGFloat)] = []

    init(kind: String, open: @escaping (Title) -> Void, play: @escaping (Title) -> Void) {
        super.init(frame: .zero)
        let lib = Library.shared
        let all = kind == "movie" ? lib.movies : lib.shows
        let word = kind == "movie" ? "Movies" : "TV Shows"
        func posters(_ list: [Title], progress: [String: Double] = [:]) -> [PosterView] {
            return list.map { t in
                let p = PosterView(t, progress: progress[t.id])
                p.onClick = open
                return p
            }
        }
        guard !all.isEmpty else {
            let empty = Look.wrapping(lib.busy || lib.updated == nil ? "Reading your \(word) from Google Drive…" : "Nothing in \(word) yet.", size: 18)
            empty.alignment = .center
            parts.append((empty, { _ in 120 }))
            addSubview(empty)
            return
        }
        // Featured: a few titles with a big picture, taking turns; the same ones while the app is open (a page built
        // again, as the posters come in, kept its banner where it was).
        let withPicture = all.filter { $0.backdrop != nil }
        let pool = withPicture.isEmpty ? all : withPicture
        if BrowsePage.featured[kind] == nil || BrowsePage.featured[kind]!.contains(where: { id in !pool.contains { $0.id == id } }) {
            BrowsePage.featured[kind] = Array(pool.shuffled().prefix(5)).map { $0.id }
        }
        let picks = BrowsePage.featured[kind]!.compactMap { id in pool.first { $0.id == id } }
        if !picks.isEmpty {
            let h = Hero(picks, start: BrowsePage.heroAt[kind] ?? 0, onPlay: { play($0) }, onInfo: { open($0) })
            parts.append((h, { _ in Hero.height(for: Page.viewport) }))
            addSubview(h)
        }
        // Continue Watching: this kind's titles started here and not finished.
        var seen = Set<String>()
        var going: [Title] = []
        var progress: [String: Double] = [:]
        for (_, spot) in Progress.continueWatching() {
            guard let t = lib.title(spot.titleID), t.kind == kind, !seen.contains(t.id) else { continue }
            seen.insert(t.id)
            going.append(t)
            progress[t.id] = spot.pos / spot.dur
        }
        if !going.isEmpty { addRow("Continue Watching", posters(going, progress: progress)) }
        let recent = all.sorted { $0.added > $1.added }.prefix(20)
        addRow("Recently Added", posters(Array(recent)))
        let grid = PosterGrid(title: "All \(word)", posters: posters(all))
        parts.append((grid, { grid.height(for: $0) }))
        addSubview(grid)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addRow(_ title: String, _ posters: [PosterView]) {
        let r = PosterRow(title: title, posters: posters)
        parts.append((r, { _ in PosterRow.height }))
        addSubview(r)
    }

    override func height(for width: CGFloat) -> CGFloat {
        return parts.reduce(CGFloat(16)) { $0 + $1.1(width) } + 40
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for (i, (v, h)) in parts.enumerated() {
            let height = h(bounds.width)
            v.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height + (i == 0 && v is Hero ? 0 : 16)
        }
    }
}

/// One title's page: its picture, name and story, Play; for a show, its seasons and episodes.
final class DetailPage: Page {
    private let item: Title
    private let backdrop = FillImage(frame: .zero)
    private let shade = NSView()
    private let name: NSTextField
    private let facts: NSTextField
    private let story: NSTextField
    private var buttons: [PageButton] = []
    private var seasonButtons: [NSButton] = []
    private var episodeRows: [EpisodeRow] = []
    private var episodes: [Episode] = []
    private var season = 1
    private let play: (String, String, Double?) -> Void
    /// Its height changed (a season picked, episodes in): the card around it lays out again.
    var onResize: (() -> Void)?
    var titleID: String { return item.id }
    /// Its first button (Play or Resume), pressed from the keyboard.
    func pressMain() { buttons.first?.clickNow() }

    /// [play]: the video, what to call it, and where to start (nil: where it was left off).
    init(_ t: Title, play: @escaping (String, String, Double?) -> Void) {
        item = t
        self.play = play
        name = Look.label(t.title, size: 40, weight: .heavy)
        facts = Look.label([t.year.map(String.init), t.kind == "movie" ? "Movie" : "TV Show"].compactMap { $0 }.joined(separator: "  ·  "), size: 15, color: Look.dim)
        story = Look.wrapping(t.overview ?? "", size: 15, color: NSColor(calibratedWhite: 0.85, alpha: 1))
        super.init(frame: .zero)
        addSubview(backdrop)
        shade.wantsLayer = true
        let g = CAGradientLayer()
        g.colors = [Look.deep.withAlphaComponent(0).cgColor, Look.deep.withAlphaComponent(0.9).cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 1)
        g.endPoint = CGPoint(x: 0.5, y: 0)
        shade.layer = g
        addSubview(shade)
        [name, facts, story].forEach { addSubview($0) }
        if let url = t.backdrop ?? t.poster ?? t.thumb { Images.shared.load(url) { [weak self] in self?.backdrop.image = $0 } }
        if t.kind == "movie", let file = t.file {
            let spot = Progress.spot(file)
            let main = PageButton(spot != nil ? "▶  Resume" : "▶  Play", main: true)
            main.onClick = { play(file, t.title, nil) }
            buttons.append(main)
            if spot != nil {
                let over = PageButton("Start Over", main: false)
                over.onClick = { play(file, t.title, 0) }
                buttons.append(over)
            }
        } else {
            let loading = Look.label("Loading episodes…", size: 15, color: Look.dim)
            addSubview(loading)
            Library.shared.episodes(of: t) { [weak self] eps in
                loading.removeFromSuperview()
                self?.show(eps)
            }
        }
        buttons.forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ eps: [Episode]) {
        episodes = eps
        let seasons = Array(Set(eps.map { $0.season })).sorted()
        // Start on the season of the episode last watched, else the first.
        let last = Progress.continueWatching().first { $0.spot.titleID == item.id }
        season = last.flatMap { l in eps.first { $0.file.id == l.file }?.season } ?? seasons.first ?? 1
        for s in seasons {
            let b = NSButton(title: s == 0 ? "Specials" : "Season \(s)", target: self, action: #selector(pickSeason(_:)))
            b.tag = s
            b.isBordered = false
            seasonButtons.append(b)
            addSubview(b)
        }
        // Resume the show where it was left off, or play its first episode.
        let next = last.flatMap { l in eps.first { $0.file.id == l.file } } ?? eps.first
        if let n = next {
            let main = PageButton(last != nil ? "▶  Resume \(code(n))" : "▶  Play \(code(n))", main: true)
            main.onClick = { [weak self] in self?.play(n.file.id, self?.episodeName(n) ?? n.label, nil) }
            buttons.append(main)
            addSubview(main)
        }
        fillSeason()
    }

    private func code(_ e: Episode) -> String { return "S\(e.season) E\(e.number ?? 1)" }
    private func episodeName(_ e: Episode) -> String { return "\(item.title) · \(code(e))" }

    @objc private func pickSeason(_ b: NSButton) { season = b.tag; fillSeason() }

    private func fillSeason() {
        for b in seasonButtons {
            let on = b.tag == season
            b.attributedTitle = NSAttributedString(string: b.title, attributes: [
                .foregroundColor: on ? NSColor.white : Look.dim,
                .font: NSFont.systemFont(ofSize: 17, weight: on ? .bold : .regular),
                .underlineStyle: on ? NSUnderlineStyle.single.rawValue : 0,
                .underlineColor: Look.cyan])
        }
        episodeRows.forEach { $0.removeFromSuperview() }
        episodeRows = episodes.filter { $0.season == season }.map { e in
            let spot = Progress.spot(e.file.id)
            let r = EpisodeRow(e, progress: spot.map { $0.pos / $0.dur })
            r.onClick = { [weak self] in self?.play(e.file.id, self?.episodeName(e) ?? e.label, nil) }
            addSubview(r)
            return r
        }
        onResize?()
        needsLayout = true
    }

    override func height(for width: CGFloat) -> CGFloat {
        let top: CGFloat = item.kind == "movie" ? 520 : 560
        return top + CGFloat(episodeRows.count) * EpisodeRow.height + 60
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        backdrop.frame = NSRect(x: 0, y: 0, width: w, height: 420)
        shade.frame = backdrop.frame
        let text = min(700, w - 96)
        name.frame = NSRect(x: 48, y: 260, width: w - 96, height: 50)
        facts.frame = NSRect(x: 48, y: 314, width: text, height: 20)
        story.frame = NSRect(x: 48, y: 342, width: text, height: 96)
        var x: CGFloat = 48
        for b in buttons {
            let bw = b.intrinsicContentSize.width
            b.frame = NSRect(x: x, y: 450, width: bw, height: 40)
            x += bw + 12
        }
        x = 48
        for b in seasonButtons {
            let bw = (b.attributedTitle.size().width) + 24
            b.frame = NSRect(x: x, y: 510, width: bw, height: 28)
            x += bw + 8
        }
        var y: CGFloat = 552
        for r in episodeRows {
            r.frame = NSRect(x: 48, y: y, width: w - 96, height: EpisodeRow.height - 8)
            y += EpisodeRow.height
        }
    }
}

/// An episode in a show's list: its picture, its name, how far it got.
final class EpisodeRow: FlippedView {
    static let height: CGFloat = 104
    var onClick: (() -> Void)?
    private let picture = FillImage(frame: .zero)
    private let name: NSTextField
    private let bar = NSView()
    private let progress: Double?

    init(_ e: Episode, progress: Double?) {
        self.progress = progress
        name = Look.label(e.label, size: 16, weight: .semibold)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.06).cgColor
        picture.layer?.cornerRadius = 8
        addSubview(picture)
        addSubview(name)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = Look.accent.cgColor
        if progress != nil { addSubview(bar) }
        if let t = e.file.thumbnail { Images.shared.load(t) { [weak self] in self?.picture.image = $0 } }
        if let ms = e.file.durationMs {
            let len = Look.label("\(Int(ms / 60000)) min", size: 13, color: Look.dim)
            len.tag = 7
            addSubview(len)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        picture.frame = NSRect(x: 8, y: 8, width: 142, height: bounds.height - 16)
        name.frame = NSRect(x: 166, y: 24, width: bounds.width - 190, height: 22)
        viewWithTag(7)?.frame = NSRect(x: 166, y: 52, width: 200, height: 18)
        if let p = progress { bar.frame = NSRect(x: 8, y: bounds.height - 12, width: 142 * CGFloat(min(1, p)), height: 4) }
    }

    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.05).cgColor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

/// What the search box found: movies and shows whose name has the words typed, A–Z.
final class SearchPage: Page {
    let query: String
    private let grid: PosterGrid?
    private let none: NSTextField?

    init(_ query: String, open: @escaping (Title) -> Void) {
        self.query = query
        let words = query.split(separator: " ").map(String.init)
        let all = Library.shared.movies + Library.shared.shows
        let found = all.filter { t in
            words.allSatisfy { t.title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        if found.isEmpty {
            grid = nil
            let n = Look.wrapping("Nothing called “\(query)”.", size: 18, color: Look.dim)
            n.alignment = .center
            none = n
        } else {
            grid = PosterGrid(title: "Results for “\(query)”", posters: found.map { t in
                let p = PosterView(t, progress: nil)
                p.onClick = open
                return p
            })
            none = nil
        }
        super.init(frame: .zero)
        if let g = grid { addSubview(g) }
        if let n = none { addSubview(n) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func height(for width: CGFloat) -> CGFloat { return 90 + (grid?.height(for: width) ?? 80) }
    override func layout() {
        super.layout()
        grid?.frame = NSRect(x: 0, y: 90, width: bounds.width, height: grid?.height(for: bounds.width) ?? 0)
        none?.frame = NSRect(x: 48, y: 130, width: bounds.width - 96, height: 40)
    }
}
