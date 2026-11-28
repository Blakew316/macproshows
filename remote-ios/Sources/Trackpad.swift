import SwiftUI
import UIKit

/// The whole screen as the Mac Pro's trackpad: one finger moves the pointer, a tap clicks (two quick taps double
/// click), a two-finger tap right-clicks, two fingers scroll, and a press held still for a moment grabs (to drag)
/// until the finger lifts. A keyboard line types into the Mac Pro.
struct TrackpadView: View {
    @EnvironmentObject var hub: Hub
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Look.background.ignoresSafeArea()
            VStack(spacing: 14) {
                Status()
                if hub.state.pointer == false && hub.online {
                    Text("On the Mac Pro, allow Woodruff Watch in System Preferences > Security & Privacy > Accessibility.")
                        .font(.footnote).foregroundStyle(Look.ice)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                TrackpadSurface(hub: hub)
                    .background(RoundedRectangle(cornerRadius: 22).fill(.white.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.12)))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                HStack(spacing: 10) {
                    TextField("Type on the Mac Pro", text: $text)
                        .focused($typing)
                        .submitLabel(.send)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.horizontal, 14).frame(height: 42)
                        .background(Capsule().fill(.white.opacity(0.1)))
                        .onSubmit {
                            if !text.isEmpty { hub.pointer(["op": "type", "text": text]) }
                            hub.pointer(["op": "key", "key": "return"])
                            text = ""
                        }
                    key("Esc", "escape")
                    key("⌫", "delete")
                }
            }
            .padding(16)
        }
    }

    private func key(_ title: String, _ name: String) -> some View {
        Button { hub.pointer(["op": "key", "key": name]) } label: {
            Text(title).font(.subheadline.weight(.semibold)).frame(width: 52, height: 42).background(Capsule().fill(.white.opacity(0.12)))
        }
        .foregroundStyle(.white)
    }
}

struct TrackpadSurface: UIViewRepresentable {
    let hub: Hub
    func makeUIView(context: Context) -> TrackpadUIView { TrackpadUIView(hub: hub) }
    func updateUIView(_ v: TrackpadUIView, context: Context) {}
}

final class TrackpadUIView: UIView {
    private let hub: Hub
    private var touchesDown = 0
    private var mostFingers = 0
    private var began = Date()
    private var travelled: CGFloat = 0
    private var last: CGPoint = .zero
    private var lastTap = Date.distantPast
    private var dragging = false
    private var holdTimer: Timer?
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let grab = UIImpactFeedbackGenerator(style: .medium)

    init(hub: Hub) {
        self.hub = hub
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }

    private func centre(_ event: UIEvent?) -> CGPoint {
        let all = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        guard !all.isEmpty else { return last }
        let pts = all.map { $0.location(in: self) }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasIdle = touchesDown == 0
        touchesDown = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? touches.count
        if wasIdle {
            began = Date()
            travelled = 0
            mostFingers = 0
            tap.prepare()
            // A finger held still: grab, to drag.
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                guard let self, self.touchesDown == 1, self.travelled < 8 else { return }
                self.dragging = true
                self.grab.impactOccurred()
                self.hub.pointer(["op": "press"])
            }
        }
        mostFingers = max(mostFingers, touchesDown)
        if touchesDown > 1 { holdTimer?.invalidate() }
        last = centre(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let now = centre(event)
        let dx = now.x - last.x, dy = now.y - last.y
        last = now
        travelled += hypot(dx, dy)
        if touchesDown >= 2 {
            hub.scroll(Double(dx) * 2, Double(dy) * 2)
        } else {
            // Faster strokes go further, as on a Mac's trackpad.
            let speed = min(hypot(dx, dy), 40)
            let gain = 1.6 + speed * 0.09
            hub.move(Double(dx * gain), Double(dy * gain))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let left = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
        touchesDown = left
        if left > 0 { last = centre(event); return }
        holdTimer?.invalidate()
        if dragging {
            dragging = false
            hub.pointer(["op": "release"])
            return
        }
        let quick = Date().timeIntervalSince(began) < 0.3 && travelled < 10
        guard quick else { return }
        if mostFingers >= 2 {
            tap.impactOccurred()
            hub.pointer(["op": "click", "right": true])
        } else {
            let double = Date().timeIntervalSince(lastTap) < 0.35
            lastTap = double ? .distantPast : Date()
            tap.impactOccurred()
            hub.pointer(["op": "click", "count": double ? 2 : 1])
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesDown = 0
        holdTimer?.invalidate()
        if dragging { dragging = false; hub.pointer(["op": "release"]) }
    }
}
