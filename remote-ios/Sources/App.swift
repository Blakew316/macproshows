import SwiftUI

@main
struct WoodruffRemoteApp: App {
    @StateObject private var hub = Hub()
    @StateObject private var keyboard = KeyboardModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(hub)
                .environmentObject(keyboard)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, now in
                    if now == .active { hub.start() } else { hub.stop() }
                }
                .onAppear { keyboard.hub = hub; hub.start() }
                .onChange(of: hub.state.typing) { _, box in keyboard.update(box) }
        }
    }
}

/// The tabs, for the Mac Pro: Trackpad (where it opens), Remote, Watch, and Search on its own.
struct RootView: View {
    // (`-tab remote` opens on another tab: for looking at each in the simulator.)
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "trackpad"
    @State private var opened: Item?
    @EnvironmentObject var hub: Hub

    var body: some View {
        ZStack {
        TabView(selection: $tab) {
            Tab("Trackpad", systemImage: "rectangle", value: "trackpad") { TrackpadView() }
            Tab("Remote", systemImage: "av.remote.fill", value: "remote") { RemoteView() }
            Tab("Watch", systemImage: "play.tv.fill", value: "watch") { WatchView(open: { opened = $0 }) }
            Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { SearchView(open: { opened = $0 }) }
        }
        .tint(Look.ice)
        // The pages stay put when a keyboard comes up; only the typing panel rises above it.
        .ignoresSafeArea(.keyboard)
            KeyboardPanel()
        }
        .sheet(item: $opened) { t in
            TitleSheet(item: t) { tab = "remote" }.environmentObject(hub)
        }
    }
}

/// Whether the Mac Pro is there: a small glass chip; beside it, Update when there's a newer build of this app.
struct StatusChip: View {
    @EnvironmentObject var hub: Hub
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            chip
            if let link = hub.update {
                Button { openURL(link) } label: {
                    Text("Update").font(.footnote.weight(.bold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(.black)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(PressScale())
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35), value: hub.update)
    }

    private var chip: some View {
        HStack(spacing: 7) {
            Circle().fill(colour).frame(width: 7, height: 7)
            Text(words).font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .animation(.easeInOut(duration: 0.3), value: words)
    }

    private var colour: Color {
        if !hub.configured || !hub.reached { return .red }
        return hub.online ? .green : .orange
    }

    private var words: String {
        if !hub.configured { return "No remote key" }
        if !hub.reached { return "No connection" }
        return hub.online ? "Mac Pro" : "Mac Pro is off"
    }
}

/// The app's buttons shrink a little under the finger, as Woodruff's do.
struct PressScale: ButtonStyle {
    var scale: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// A round glass key: a symbol, or a short word ([text], as "esc").
struct RoundKey: View {
    var symbol: String
    var label: String
    var text: String? = nil
    var size: CGFloat = 64
    var tint: Color? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let text { Text(text).font(.system(size: size * 0.27, weight: .bold)) }
                else { Image(systemName: symbol).font(.system(size: size * 0.33, weight: .semibold)) }
            }
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? Glass.regular.interactive(), in: .circle)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }
}

/// A white capsule (Play), or a glass one.
struct PillButton: View {
    var title: String
    var symbol: String? = nil
    var main = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.headline)
            .padding(.horizontal, 24).frame(height: 48)
            .foregroundStyle(main ? .black : .white)
            .background { if main { Capsule().fill(.white) } }
            .glassEffect(main ? Glass.identity : Glass.regular.interactive(), in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
    }
}

func remaining(_ pos: Double?, _ dur: Double?) -> String {
    let left = max(0, (dur ?? 0) - (pos ?? 0))
    let m = Int(left / 60)
    return m >= 60 ? "\(m / 60)h \(m % 60)m left" : "\(max(1, m))m left"
}
