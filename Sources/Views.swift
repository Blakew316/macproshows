import AppKit

/// The Woodruff look, from its icon: steel blue fading to deep navy, a cyan glow, ice-blue for what's highlighted.
enum Look {
    static let steel = NSColor(srgbRed: 0.220, green: 0.325, blue: 0.443, alpha: 1)
    static let mid = NSColor(srgbRed: 0.114, green: 0.200, blue: 0.314, alpha: 1)
    static let deep = NSColor(srgbRed: 0.031, green: 0.067, blue: 0.122, alpha: 1)
    static let cyan = NSColor(srgbRed: 0.227, green: 0.678, blue: 0.875, alpha: 1)
    static let ice = NSColor(srgbRed: 0.659, green: 0.831, blue: 0.961, alpha: 1)
    static let background = deep
    static let card = NSColor(calibratedWhite: 1, alpha: 0.08)
    static let text = NSColor.white
    static let dim = NSColor(calibratedWhite: 1, alpha: 0.62)
    static let accent = cyan

    static func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Look.text) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = NSFont.systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        return l
    }

    static func wrapping(_ s: String, size: CGFloat, color: NSColor = Look.dim) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = NSFont.systemFont(ofSize: size)
        l.textColor = color
        l.isSelectable = false
        return l
    }
}

/// The page behind everything: the icon's background, steel blue at the top fading to deep navy, a soft cyan glow.
final class Backdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colors: [Look.steel, Look.mid, Look.deep])?.draw(in: bounds, angle: -90)
        let glow = NSGradient(colors: [Look.cyan.withAlphaComponent(0.14), Look.cyan.withAlphaComponent(0)])
        let c = NSPoint(x: bounds.midX, y: bounds.height * 0.6)
        glow?.draw(fromCenter: c, radius: 0, toCenter: c, radius: max(bounds.width, bounds.height) * 0.6, options: [])
    }
}

/// A view whose y runs downwards, as a page reads.
class FlippedView: NSView {
    override var isFlipped: Bool { return true }
    /// A title's card is up and this isn't part of it: it's under the card, and leaves the pointer alone.
    var underCard: Bool {
        guard let c = DetailCard.current else { return false }
        return !isDescendant(of: c)
    }
}

/// The app's capsule button: black on white (Play), or white on frosted glass.
final class PageButton: NSButton {
    private let main: Bool
    var onClick: (() -> Void)?

    init(_ title: String, main: Bool) {
        self.main = main
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 20
        layer?.backgroundColor = (main ? NSColor.white : NSColor(calibratedWhite: 1, alpha: 0.18)).cgColor
        layer?.borderWidth = main ? 0 : 1
        layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.25).cgColor
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: main ? NSColor.black : NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .paragraphStyle: centred])
        alignment = .center
        target = self
        action = #selector(clicked)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick?() }
    /// Does what a click on it does (Return on a title's card).
    func clickNow() { onClick?() }
    /// A click counts even when it's the one that brings the window forward.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    override var intrinsicContentSize: NSSize {
        let s = attributedTitle.size()
        return NSSize(width: s.width + 44, height: 40)
    }
}

/// A picture that fills its frame, cropped (posters, backdrops).
final class FillImage: NSView {
    var image: NSImage? {
        didSet { layer?.contents = image }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
        layer?.backgroundColor = Look.card.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// One title in a row: its poster (or Drive's picture of it, with its name on it) with its name under it, and a cyan
/// bar for how far it got.
final class PosterView: FlippedView {
    static let picture = NSSize(width: 150, height: 225)
    static let size = NSSize(width: 150, height: 225 + 40)

    let item: Title
    var onClick: ((Title) -> Void)?
    private let art = FillImage(frame: NSRect(origin: .zero, size: PosterView.picture))
    private let onArt: NSTextField
    private let name: NSTextField
    private var hover = false { didSet { art.layer?.borderWidth = hover ? 3 : 0 } }

    init(_ t: Title, progress: Double? = nil, caption: String? = nil) {
        item = t
        onArt = Look.wrapping(t.title, size: 14, color: Look.text)
        name = Look.label(t.title, size: 12, weight: .medium)
        super.init(frame: NSRect(origin: .zero, size: PosterView.size))
        art.layer?.cornerRadius = 12
        art.layer?.borderColor = Look.ice.cgColor
        addSubview(art)
        // The name sits on the card until a poster comes (Drive's pictures are frames, without the title on them).
        onArt.alignment = .center
        onArt.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        onArt.frame = NSRect(x: 10, y: PosterView.picture.height / 2 - 30, width: PosterView.picture.width - 20, height: 60)
        addSubview(onArt)
        name.frame = NSRect(x: 2, y: PosterView.picture.height + 6, width: PosterView.picture.width - 4, height: 16)
        addSubview(name)
        if let c = caption {
            let line = Look.label(c, size: 11, color: Look.ice)
            line.frame = NSRect(x: 2, y: PosterView.picture.height + 22, width: PosterView.picture.width - 4, height: 14)
            addSubview(line)
        }
        if let p = progress, p > 0 {
            let track = NSView(frame: NSRect(x: 10, y: PosterView.picture.height - 12, width: PosterView.picture.width - 20, height: 4))
            track.wantsLayer = true
            track.layer?.cornerRadius = 2
            track.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.3).cgColor
            let bar = NSView(frame: NSRect(x: 0, y: 0, width: track.frame.width * CGFloat(min(1, p)), height: 4))
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 2
            bar.layer?.backgroundColor = Look.cyan.cgColor
            track.addSubview(bar)
            addSubview(track)
        }
        if let url = t.poster ?? t.thumb {
            Images.shared.load(url) { [weak self] img in
                guard let self = self, let img = img else { return }
                self.art.image = img
                if t.poster != nil { self.onArt.isHidden = true } else {
                    // Drive's frame, darkened so the name on it reads.
                    self.art.layer?.opacity = 0.55
                }
            }
        }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        toolTip = t.year.map { "\(t.title) (\($0))" } ?? t.title
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { guard !underCard else { return }; hover = true; NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { hover = false; if !underCard { NSCursor.arrow.set() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override func mouseUp(with event: NSEvent) {
        if !underCard, bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(item) }
    }
}

/// A titled row of posters that scrolls sideways, with arrows at its ends for a mouse without a sideways wheel.
final class PosterRow: FlippedView {
    static let height: CGFloat = 40 + PosterView.size.height + 24

    private let scroll = NSScrollView()
    private let strip = FlippedView()
    private let left = NSButton(), right = NSButton()

    init(title: String, posters: [PosterView]) {
        super.init(frame: .zero)
        let label = Look.label(title + "  ›", size: 20, weight: .bold)
        label.frame = NSRect(x: 48, y: 4, width: 600, height: 26)
        addSubview(label)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.documentView = strip
        addSubview(scroll)
        var x: CGFloat = 48
        for p in posters {
            p.setFrameOrigin(NSPoint(x: x, y: 0))
            strip.addSubview(p)
            x += PosterView.size.width + 10
        }
        strip.frame = NSRect(x: 0, y: 0, width: x + 38, height: PosterView.size.height)
        for (b, arrow) in [(left, "‹"), (right, "›")] {
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.backgroundColor = Look.deep.withAlphaComponent(0.6).cgColor
            b.attributedTitle = NSAttributedString(string: arrow, attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 40, weight: .light)])
            b.target = self
            addSubview(b)
        }
        left.action = #selector(pageLeft)
        right.action = #selector(pageRight)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = NSRect(x: 0, y: 40, width: bounds.width, height: PosterView.size.height)
        left.frame = NSRect(x: 0, y: 40, width: 40, height: PosterView.picture.height)
        right.frame = NSRect(x: bounds.width - 40, y: 40, width: 40, height: PosterView.picture.height)
        let fits = strip.frame.width <= bounds.width
        left.isHidden = fits
        right.isHidden = fits
    }

    @objc private func pageLeft() { page(-1) }
    @objc private func pageRight() { page(1) }

    private func page(_ direction: CGFloat) {
        let clip = scroll.contentView
        let maxX = max(0, strip.frame.width - clip.bounds.width)
        let x = min(maxX, max(0, clip.bounds.origin.x + direction * (clip.bounds.width - 120)))
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.3
            clip.animator().setBoundsOrigin(NSPoint(x: x, y: 0))
        }, completionHandler: nil)
        scroll.reflectScrolledClipView(clip)
    }
}

/// Every title in a grid that wraps to the window's width (the "All Movies" / "All Shows" part of a page).
final class PosterGrid: FlippedView {
    private let posters: [PosterView]
    private let label: NSTextField

    init(title: String, posters: [PosterView]) {
        self.posters = posters
        label = Look.label(title, size: 20, weight: .bold)
        super.init(frame: .zero)
        addSubview(label)
        posters.forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// How tall it is at [width].
    func height(for width: CGFloat) -> CGFloat {
        let per = max(1, Int((width - 96 + 10) / (PosterView.size.width + 10)))
        let rows = (posters.count + per - 1) / per
        return 40 + CGFloat(rows) * (PosterView.size.height + 14) + 20
    }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: 48, y: 4, width: 600, height: 26)
        let per = max(1, Int((bounds.width - 96 + 10) / (PosterView.size.width + 10)))
        for (i, p) in posters.enumerated() {
            p.setFrameOrigin(NSPoint(x: 48 + CGFloat(i % per) * (PosterView.size.width + 10),
                                     y: 40 + CGFloat(i / per) * (PosterView.size.height + 14)))
        }
    }
}

/// The big picture at the top of a page, as the Apple TV draws it: most of the window, one title's backdrop with its
/// name, story, Play and Details over it. Five titles take turns, as Woodruff's banner does: one every twelve seconds,
/// fading slowly from one to the next.
final class Hero: FlippedView {
    /// How tall it is in a window [height] tall: most of it, as on a TV.
    static func height(for windowHeight: CGFloat) -> CGFloat { return max(440, (windowHeight * 0.74).rounded()) }

    private let picture = FillImage(frame: .zero)
    private let shade = NSView()
    private let name: NSTextField
    private let story: NSTextField
    private let play = PageButton("▶  Play", main: true)
    private let info = PageButton("Details", main: false)
    private let titles: [Title]
    private var index = 0
    private var turn: Timer?
    private let onPlay: (Title) -> Void, onInfo: (Title) -> Void

    init(_ titles: [Title], start: Int, onPlay: @escaping (Title) -> Void, onInfo: @escaping (Title) -> Void) {
        self.titles = titles
        self.onPlay = onPlay
        self.onInfo = onInfo
        index = titles.isEmpty ? 0 : start % titles.count
        name = Look.label("", size: 46, weight: .heavy)
        story = Look.wrapping("", size: 15, color: NSColor(calibratedWhite: 0.9, alpha: 1))
        super.init(frame: .zero)
        addSubview(picture)
        // Only a soft darkening from the left, behind the words.
        shade.wantsLayer = true
        let g = CAGradientLayer()
        g.colors = [Look.deep.withAlphaComponent(0.7).cgColor, Look.deep.withAlphaComponent(0).cgColor]
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 0.6, y: 0.5)
        shade.layer = g
        addSubview(shade)
        name.shadow = { let sh = NSShadow(); sh.shadowBlurRadius = 8; sh.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.6); return sh }()
        story.shadow = name.shadow
        [name, story, play, info].forEach { addSubview($0) }
        play.onClick = { [weak self] in if let t = self?.current { self?.onPlay(t) } }
        info.onClick = { [weak self] in if let t = self?.current { self?.onInfo(t) } }
        show(animated: false)
        if titles.count > 1 {
            turn = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] _ in self?.next() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { turn?.invalidate() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { turn?.invalidate(); turn = nil }
    }

    private var current: Title? { return titles.isEmpty ? nil : titles[index] }

    private func next() {
        guard !titles.isEmpty else { return }
        index = (index + 1) % titles.count
        show(animated: true)
    }

    private func show(animated: Bool) {
        guard let t = current else { return }
        if animated {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 1.5
            layer?.add(fade, forKey: "turn")
        }
        name.stringValue = t.title
        story.stringValue = t.overview ?? ""
        picture.image = nil
        if let url = t.backdrop ?? t.thumb {
            Images.shared.load(url) { [weak self] img in
                guard let self = self, self.current?.id == t.id else { return }
                self.picture.image = img
            }
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        picture.frame = bounds
        shade.frame = bounds
        let w = min(620, bounds.width - 96)
        let bottom = bounds.height - 56
        play.frame = NSRect(x: 48, y: bottom - 40, width: play.intrinsicContentSize.width, height: 40)
        info.frame = NSRect(x: 48 + play.frame.width + 12, y: bottom - 40, width: info.intrinsicContentSize.width, height: 40)
        story.frame = NSRect(x: 48, y: bottom - 40 - 16 - 88, width: w, height: 88)
        name.frame = NSRect(x: 48, y: story.frame.minY - 60, width: w, height: 56)
    }
}
