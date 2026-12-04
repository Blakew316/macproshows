import SwiftUI
import UIKit

/// The Mac page: the phone as the Mac Pro's trackpad, and as little else as Settings leaves on it. One finger
/// moves the pointer, a tap clicks (two quick taps double click), a two-finger tap right-clicks, two fingers scroll,
/// and a finger held still for a moment grabs (to drag) until it lifts. Each click, grab and let-go is felt;
/// scrolling ticks. Above the pad are whether the Mac Pro is there, the Wake Display button beside that (for a
/// screen that came back on showing nothing) and the keyboard's button (the keyboard also comes up by itself
/// when the Mac Pro has a text box open: KeyboardPanel), and a strip of shortcut keys when Settings puts one there. Escape and the modifier keys are in the pad's own bottom edge (EdgeKeys).
struct TrackpadView: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel
    @AppStorage(Prefs.strip) private var strip = false
    @AppStorage(Prefs.modifierKeys) private var modifierKeys = true
    @AppStorage(Prefs.keyboardButton) private var keyboardButton = true
    @AppStorage(Prefs.edgeOpen) private var edgeOpen = true
    @AppStorage(Prefs.speed) private var speed = Tracking.usual
    @AppStorage(Prefs.natural) private var natural = true

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                StatusChip(wake: true)
                Spacer()
                if keyboardButton {
                    RoundKey(symbol: "keyboard", label: "Keyboard", size: 44,
                             tint: hub.state.typing != nil ? Look.cyan.opacity(0.5) : nil) { keyboard.openByHand() }
                }
            }
            // (As tall with the button as without it, so the pad's top edge stays where it is.)
            .frame(minHeight: 44)
            if strip { StripKeys() }
            // A Magic Trackpad in space black: a matte face, a soft sheen at the top, a fine edge.
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.21), Color(white: 0.16), Color(white: 0.13)],
                                         startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(RadialGradient(colors: [.white.opacity(0.07), .clear], center: .top, startRadius: 0, endRadius: 320))
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.06), .black.opacity(0.4)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                TrackpadSurface(hub: hub, speed: speed, natural: natural) { keyboard.clicked() }
                    .clipShape(.rect(cornerRadius: 26, style: .continuous))
                if modifierKeys { EdgeKeys(open: $edgeOpen) }
            }
            .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .background(Color.black)
    }
}

/// Escape and the modifier keys in the trackpad's bottom edge (ModifierRow), under a grabber. A flick up on the
/// grabber, or a tap, brings them; a flick down puts them away and the whole pad is the trackpad's again. Command,
/// then a click on the pad, is a Command-click.
struct EdgeKeys: View {
    @Binding var open: Bool

    var body: some View {
        VStack(spacing: 2) {
            grabber
            if open {
                ModifierRow()
                    .padding(6)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    // (A finger between two keys is on the keys' bar, not on the trackpad under it.)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: open)
    }

    /// The small bar the keys are pulled up and pushed down by; wider than it looks, for a finger to find.
    private var grabber: some View {
        Capsule().fill(.white.opacity(0.3))
            .frame(width: 40, height: 5)
            .frame(width: 140, height: 26)
            .contentShape(Rectangle())
            .onTapGesture { set(!open) }
            .gesture(DragGesture(minimumDistance: 6).onEnded { drag in
                if drag.translation.height < -6 { set(true) } else if drag.translation.height > 6 { set(false) }
            })
            .accessibilityElement()
            .accessibilityLabel(open ? "Hide the modifier keys" : "Show the modifier keys")
            .accessibilityAddTraits(.isButton)
    }

    private func set(_ on: Bool) {
        withAnimation(.snappy) { open = on }
    }
}

/// The strip Settings can put above the trackpad: Escape, Mission Control, Launchpad and Spotlight
/// (MacCommands.strip), and a key that plays and pauses.
struct StripKeys: View {
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        HStack(spacing: KeyCap.gap) {
            ForEach(MacCommands.strip) { key in
                KeyCap(symbol: key.symbol, word: key.word, spoken: key.title) { keyboard.run(key) }
            }
            KeyCap(symbol: "playpause.fill", word: "play", spoken: "Play or pause") { keyboard.play() }
        }
        .frame(height: KeyCap.height)
        // (A key's word is sized for its key: it doesn't grow past it with the phone's text size.)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The trackpad's face, which takes the fingers (TrackpadUIView): with the tracking speed and the scrolling's
/// direction Settings has, and word of each click, for the modifier that was down for one.
struct TrackpadSurface: UIViewRepresentable {
    let hub: Hub
    var speed: Double
    var natural: Bool
    var clicked: () -> Void

    func makeUIView(context: Context) -> TrackpadUIView { TrackpadUIView(hub: hub) }

    func updateUIView(_ pad: TrackpadUIView, context: Context) {
        pad.speed = speed
        pad.natural = natural
        pad.clicked = clicked
    }
}

final class TrackpadUIView: UIView {
    private let hub: Hub
    /// The tracking speed (0 to 1) and whether the page scrolls with the fingers, as Settings has them.
    var speed = Tracking.usual
    var natural = true
    /// A click was made, or what was dragged let go.
    var clicked: () -> Void = {}
    private var fingers = 0
    private var mostFingers = 0
    private var began = Date()
    private var travelled: CGFloat = 0
    private var last: CGPoint = .zero
    private var lastTap = Date.distantPast
    private var dragging = false
    private var holdTimer: Timer?
    private var scrolled: CGFloat = 0
    /// Two-finger scrolling's speed as the fingers lift (points a second), and the glide after it, as a Mac's
    /// trackpad has.
    private var velocity = CGVector.zero
    private var lastMove = Date()
    private var glide: CADisplayLink?
    private var wasScrolling = false
    private var glows: [ObjectIdentifier: CALayer] = [:]
    private let click = UIImpactFeedbackGenerator(style: .rigid)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let tick = UISelectionFeedbackGenerator()

    init(hub: Hub) {
        self.hub = hub
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }

    private func live(_ event: UIEvent?) -> [UITouch] {
        (event?.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
    }

    private func centre(_ event: UIEvent?) -> CGPoint {
        let pts = live(event).map { $0.location(in: self) }
        guard !pts.isEmpty else { return last }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    // MARK: A glow under each finger

    private func glow(for t: UITouch) {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: 74, height: 74)
        l.cornerRadius = 37
        l.backgroundColor = UIColor.white.withAlphaComponent(0.08).cgColor
        l.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        l.borderWidth = 1
        l.shadowColor = UIColor(red: 0.66, green: 0.83, blue: 0.96, alpha: 1).cgColor
        l.shadowOpacity = 0.5
        l.shadowRadius = 18
        l.shadowOffset = .zero
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.position = t.location(in: self)
        layer.addSublayer(l)
        CATransaction.commit()
        l.transform = CATransform3DMakeScale(0.6, 0.6, 1)
        l.transform = CATransform3DIdentity
        glows[ObjectIdentifier(t)] = l
    }

    private func moveGlows(_ touches: Set<UITouch>) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for t in touches { glows[ObjectIdentifier(t)]?.position = t.location(in: self) }
        CATransaction.commit()
    }

    private func dropGlows(_ touches: Set<UITouch>) {
        for t in touches {
            guard let l = glows.removeValue(forKey: ObjectIdentifier(t)) else { continue }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
            l.opacity = 0
            l.transform = CATransform3DMakeScale(1.3, 1.3, 1)
            CATransaction.commit()
        }
    }

    private func pulse(_ strong: Bool) {
        for l in glows.values {
            let a = CABasicAnimation(keyPath: "transform.scale")
            a.fromValue = strong ? 0.82 : 0.88
            a.toValue = 1
            a.duration = 0.18
            l.add(a, forKey: "pulse")
        }
    }

    // MARK: Touches

    @objc private func glideStep(_ link: CADisplayLink) {
        let dt = link.targetTimestamp - link.timestamp
        velocity.dx *= 0.94; velocity.dy *= 0.94
        if hypot(velocity.dx, velocity.dy) < 40 { stopGlide(); return }
        hub.scroll(Double(velocity.dx * dt), Double(velocity.dy * dt))
    }

    private func stopGlide() {
        glide?.invalidate()
        glide = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopGlide()
        touches.forEach(glow)
        let wasIdle = fingers == 0
        fingers = live(event).count
        if wasIdle {
            velocity = .zero
            wasScrolling = false
            began = Date()
            travelled = 0
            mostFingers = 0
            scrolled = 0
            click.prepare(); tick.prepare()
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                guard let self, self.fingers == 1, self.travelled < 8 else { return }
                self.dragging = true
                self.heavy.impactOccurred(intensity: 0.9)
                self.pulse(true)
                self.hub.pointer(Holding.press)
            }
        }
        mostFingers = max(mostFingers, fingers)
        if fingers > 1 { holdTimer?.invalidate() }
        last = centre(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        moveGlows(touches)
        let now = centre(event)
        let dx = now.x - last.x, dy = now.y - last.y
        last = now
        travelled += hypot(dx, dy)
        if fingers >= 2 {
            wasScrolling = true
            let now2 = Date()
            let t = max(0.004, now2.timeIntervalSince(lastMove))
            lastMove = now2
            let sx = Tracking.scroll(Double(dx), natural: natural), sy = Tracking.scroll(Double(dy), natural: natural)
            // The speed, smoothed, for the glide when the fingers lift.
            velocity = CGVector(dx: velocity.dx * 0.6 + CGFloat(sx / t) * 0.4, dy: velocity.dy * 0.6 + CGFloat(sy / t) * 0.4)
            hub.scroll(sx, sy)
            scrolled += abs(dy) + abs(dx)
            if scrolled > 44 { scrolled = 0; tick.selectionChanged() }
        } else {
            // Faster strokes go further, as on a Mac's trackpad; how far is Settings' tracking speed.
            let gain = CGFloat(Tracking.gain(stroke: Double(hypot(dx, dy)), setting: speed))
            hub.move(Double(dx * gain), Double(dy * gain))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        dropGlows(touches)
        let left = live(event).count
        fingers = left
        if left > 0 { last = centre(event); return }
        holdTimer?.invalidate()
        let lift = Holding.lift(dragging: dragging, scrolled: wasScrolling)
        // The button held for a drag is let go, whatever the fingers did meanwhile (a second one joining scrolls).
        if lift.release {
            dragging = false
            soft.impactOccurred()
            hub.pointer(["op": "release"])
            clicked()
        }
        // A flick: it keeps scrolling and slows, unless the fingers had stopped before lifting.
        if lift.flick {
            wasScrolling = false
            if Date().timeIntervalSince(lastMove) < 0.06, hypot(velocity.dx, velocity.dy) > 300 {
                let link = CADisplayLink(target: self, selector: #selector(glideStep(_:)))
                link.add(to: .main, forMode: .common)
                glide = link
            } else {
                velocity = .zero
            }
        }
        let quick = Date().timeIntervalSince(began) < 0.3 && travelled < 10
        guard lift.tap, quick else { return }
        if mostFingers >= 2 {
            heavy.impactOccurred(intensity: 0.8)
            hub.pointer(["op": "click", "right": true])
        } else {
            let double = Date().timeIntervalSince(lastTap) < 0.35
            lastTap = double ? .distantPast : Date()
            click.impactOccurred(intensity: double ? 1 : 0.85)
            hub.pointer(["op": "click", "count": double ? 2 : 1])
        }
        clicked()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dropGlows(touches)
        fingers = 0
        holdTimer?.invalidate()
        if dragging { dragging = false; hub.pointer(["op": "release"]); clicked() }
    }
}
