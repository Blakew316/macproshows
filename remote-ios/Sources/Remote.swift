import SwiftUI

/// The remote, as Woodruff's: the round clickpad (swipe or press the
/// arrows, OK in the middle; OK plays and pauses a film), Back and Mute, the keyboard, the volume rocker.
struct RemoteView: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        GeometryReader { g in
            // The clickpad as wide as the screen allows (and the height leaves room for the keys under it); the keys
            // scale with it, so the whole remote stays in proportion on any iPhone.
            let pad = min(g.size.width - 40, g.size.height * 0.56, 430)
            let key = min(80, max(58, pad * 0.2))
            let gap = key * 0.26
            VStack(spacing: 0) {
                HStack {
                    StatusChip()
                    Spacer()
                }
                .padding(.horizontal, 20)
                Spacer(minLength: 12)
                Clickpad(size: pad) { send($0) }
                    // Full Screen and Close Film in the square's top corners, clear of the circle.
                    .overlay(alignment: .topLeading) {
                        RoundKey(symbol: "arrow.up.left.and.arrow.down.right", label: "Full Screen", size: key * 0.78) { hub.send(["op": "fullscreen"]) }
                            .offset(x: -6, y: -6)
                    }
                    .overlay(alignment: .topTrailing) {
                        RoundKey(symbol: "xmark", label: "Close Film", size: key * 0.78) { hub.send(["op": "close"]) }
                            .offset(x: 6, y: -6)
                    }
                Spacer(minLength: 16)
                keys(key, gap)
                    .frame(width: pad)
                Spacer(minLength: 10).frame(maxHeight: 24)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .padding(.top, 6)
        .background(Color.black)
    }

    private func keys(_ key: CGFloat, _ gap: CGFloat) -> some View {
        GlassEffectContainer(spacing: gap) {
            HStack(alignment: .center, spacing: 0) {
                VStack(spacing: gap) {
                    RoundKey(symbol: "chevron.backward", label: "Back", size: key) { hub.send(["op": "key", "key": "escape"]) }
                    RoundKey(symbol: (hub.state.muted ?? false) ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Mute", size: key) { hub.send(["op": "mute"]) }
                }
                Spacer(minLength: 0)
                RoundKey(symbol: "keyboard", label: "Keyboard", size: key, tint: hub.state.typing != nil ? Look.cyan.opacity(0.5) : nil) { keyboard.openByHand() }
                Spacer(minLength: 0)
                VolumeRocker(width: key, height: key * 2 + gap) { up in hub.send(["op": "volume", "by": up ? 6 : -6]) }
            }
        }
    }

    private func send(_ key: String) {
        // OK plays and pauses a film; on the Mac Pro's pages it's Return.
        if key == "ok" {
            if hub.state.playing { hub.send(["op": "toggle"]) } else { hub.send(["op": "key", "key": "return"]) }
            return
        }
        hub.send(["op": "key", "key": key])
    }
}

/// Woodruff's round clickpad: press an arrow or OK, or swipe; a soft ring where the finger is.
struct Clickpad: View {
    var size: CGFloat
    var onKey: (String) -> Void
    @State private var pressed: String?
    @State private var touch: CGPoint?
    @State private var began = false
    @State private var bumps = 0

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.15, green: 0.15, blue: 0.16))
                .overlay(Circle().strokeBorder(.white.opacity(0.06)))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            Circle().fill(Color(red: 0.22, green: 0.22, blue: 0.23).opacity(pressed == "ok" ? 0.7 : 1))
                .frame(width: size * 0.42, height: size * 0.42)
                .overlay(Text("OK").font(.title3.weight(.semibold)).foregroundStyle(.secondary))
                .scaleEffect(pressed == "ok" ? 0.96 : 1)
            if let touch {
                Circle().fill(.white.opacity(0.07))
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    .frame(width: size * 0.22, height: size * 0.22)
                    .position(touch)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            ForEach(["up", "down", "left", "right"], id: \.self) { d in
                Image(systemName: "chevron.\(d)")
                    .font(.system(size: size * 0.055, weight: .semibold))
                    .foregroundStyle(pressed == d ? Color.primary : .secondary)
                    .scaleEffect(pressed == d ? 1.25 : 1)
                    .offset(offset(d, size * 0.38))
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.22, dampingFraction: 0.65), value: pressed)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: bumps)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    withAnimation(.interactiveSpring(response: 0.18)) { touch = v.location }
                    if !began { began = true; pressed = zoneAt(v.startLocation) }
                }
                .onEnded { v in
                    withAnimation(.easeOut(duration: 0.25)) { touch = nil }
                    defer { pressed = nil; began = false }
                    let dx = v.translation.width, dy = v.translation.height
                    let key = max(abs(dx), abs(dy)) >= 26
                        ? (abs(dx) > abs(dy) ? (dx > 0 ? "right" : "left") : (dy > 0 ? "down" : "up"))
                        : zoneAt(v.startLocation)
                    bumps += 1
                    onKey(key)
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Clickpad")
        .accessibilityAction(named: "OK") { onKey("ok") }
        .accessibilityAction(named: "Up") { onKey("up") }
        .accessibilityAction(named: "Down") { onKey("down") }
        .accessibilityAction(named: "Left") { onKey("left") }
        .accessibilityAction(named: "Right") { onKey("right") }
    }

    private func zoneAt(_ p: CGPoint) -> String {
        let dx = p.x - size / 2, dy = p.y - size / 2
        if hypot(dx, dy) < size * 0.21 { return "ok" }
        return abs(dx) > abs(dy) ? (dx > 0 ? "right" : "left") : (dy > 0 ? "down" : "up")
    }

    private func offset(_ d: String, _ r: CGFloat) -> CGSize {
        switch d {
        case "up": return CGSize(width: 0, height: -r)
        case "down": return CGSize(width: 0, height: r)
        case "left": return CGSize(width: -r, height: 0)
        default: return CGSize(width: r, height: 0)
        }
    }
}

/// The tall + / − capsule.
struct VolumeRocker: View {
    var width: CGFloat = 64
    var height: CGFloat = 146
    var send: (Bool) -> Void
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 0) {
            half("plus", up: true)
            Rectangle().fill(.separator).frame(width: width * 0.38, height: 0.5)
            half("minus", up: false)
        }
        .frame(width: width, height: height)
        .glassEffect(.regular.interactive(), in: .capsule)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }

    private func half(_ symbol: String, up: Bool) -> some View {
        Button { taps += 1; send(up) } label: {
            Image(systemName: symbol).font(.system(size: width * 0.33, weight: .semibold))
                .frame(width: width, height: height / 2).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .foregroundStyle(.white)
        .accessibilityLabel(up ? "Volume up" : "Volume down")
    }
}
