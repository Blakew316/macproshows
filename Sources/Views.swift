import AppKit

/// The look: near-black, white text, Netflix red for what's chosen.
enum Look {
    static let background = NSColor(calibratedWhite: 0.08, alpha: 1)
    static let card = NSColor(calibratedWhite: 0.16, alpha: 1)
    static let text = NSColor.white
    static let dim = NSColor(calibratedWhite: 0.65, alpha: 1)
    static let accent = NSColor(calibratedRed: 0.90, green: 0.04, blue: 0.08, alpha: 1)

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

/// A view whose y runs downwards, as a page reads.
class FlippedView: NSView {
    override var isFlipped: Bool { return true }
}

/// A plain button drawn on the dark page: white on red (main), or white on grey.
final class PageButton: NSButton {
    private let main: Bool
    var onClick: (() -> Void)?

    init(_ title: String, main: Bool) {
        self.main = main
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = (main ? Look.accent : NSColor(calibratedWhite: 1, alpha: 0.18)).cgColor
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .semibold)])
        target = self
        action = #selector(clicked)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { onClick?() }

    override var intrinsicContentSize: NSSize {
        let s = attributedTitle.size()
        return NSSize(width: s.width + 40, height: 38)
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

/// One title in a row: its poster (or Drive's picture of it, with its name on it), a red bar for how far it got.
final class PosterView: FlippedView {
    static let size = NSSize(width: 150, height: 225)

    let item: Title
    var onClick: ((Title) -> Void)?
    private let picture = FillImage(frame: NSRect(origin: .zero, size: PosterView.size))
    private let name: NSTextField
    private var hover = false { didSet { layer?.borderWidth = hover ? 3 : 0 } }

    init(_ t: Title, progress: Double? = nil) {
        item = t
        name = Look.wrapping(t.title, size: 13, color: Look.text)
        super.init(frame: NSRect(origin: .zero, size: PosterView.size))
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.cgColor
        addSubview(picture)
        // The name sits on the card until a poster comes (Drive's pictures are frames, without the title on them).
        name.alignment = .center
        name.frame = NSRect(x: 8, y: PosterView.size.height / 2 - 30, width: PosterView.size.width - 16, height: 60)
        addSubview(name)
        if let p = progress, p > 0 {
            let track = NSView(frame: NSRect(x: 0, y: PosterView.size.height - 4, width: PosterView.size.width, height: 4))
            track.wantsLayer = true
            track.layer?.backgroundColor = NSColor(calibratedWhite: 0.3, alpha: 1).cgColor
            let bar = NSView(frame: NSRect(x: 0, y: 0, width: PosterView.size.width * CGFloat(min(1, p)), height: 4))
            bar.wantsLayer = true
            bar.layer?.backgroundColor = Look.accent.cgColor
            track.addSubview(bar)
            addSubview(track)
        }
        let url = t.poster ?? t.thumb
        if let url = url {
            Images.shared.load(url) { [weak self] img in
                guard let self = self, let img = img else { return }
                self.picture.image = img
                if t.poster != nil { self.name.isHidden = true } else {
                    // Drive's frame, darkened so the name on it reads.
                    self.picture.layer?.opacity = 0.55
                }
            }
        }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        toolTip = t.year.map { "\(t.title) (\($0))" } ?? t.title
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { hover = true; NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { hover = false; NSCursor.arrow.set() }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(item) }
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
        let label = Look.label(title, size: 20, weight: .bold)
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
            b.layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.55).cgColor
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
        left.frame = NSRect(x: 0, y: 40, width: 40, height: PosterView.size.height)
        right.frame = NSRect(x: bounds.width - 40, y: 40, width: 40, height: PosterView.size.height)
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

/// The big picture at the top of a page: one title's backdrop, its name and story, Play and More Info.
final class Hero: FlippedView {
    static let height: CGFloat = 440

    private let picture = FillImage(frame: .zero)
    private let shade = NSView()
    private let name: NSTextField
    private let story: NSTextField
    private let play = PageButton("▶  Play", main: false)
    private let info = PageButton("More Info", main: false)

    init(_ t: Title, onPlay: @escaping () -> Void, onInfo: @escaping () -> Void) {
        name = Look.label(t.title, size: 44, weight: .heavy)
        story = Look.wrapping(t.overview ?? "", size: 15, color: NSColor(calibratedWhite: 0.85, alpha: 1))
        super.init(frame: .zero)
        addSubview(picture)
        shade.wantsLayer = true
        let g = CAGradientLayer()
        g.colors = [NSColor(calibratedWhite: 0.08, alpha: 0.95).cgColor, NSColor.clear.cgColor]
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 0.75, y: 0.5)
        shade.layer = g
        addSubview(shade)
        [name, story, play, info].forEach { addSubview($0) }
        play.layer?.backgroundColor = NSColor.white.cgColor
        play.attributedTitle = NSAttributedString(string: "▶  Play", attributes: [.foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 15, weight: .semibold)])
        play.onClick = onPlay
        info.onClick = onInfo
        if let url = t.backdrop ?? t.thumb {
            Images.shared.load(url) { [weak self] img in self?.picture.image = img }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        picture.frame = bounds
        shade.frame = bounds
        let w = min(560, bounds.width - 96)
        name.frame = NSRect(x: 48, y: 150, width: w, height: 54)
        story.frame = NSRect(x: 48, y: 212, width: w, height: 110)
        play.frame = NSRect(x: 48, y: 340, width: play.intrinsicContentSize.width, height: 40)
        info.frame = NSRect(x: 48 + play.frame.width + 12, y: 340, width: info.intrinsicContentSize.width, height: 40)
    }
}
