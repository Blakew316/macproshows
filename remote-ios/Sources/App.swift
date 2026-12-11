import SwiftUI

@main
struct WoodruffRemoteApp: App {
    @StateObject private var hub = Hub()
    @StateObject private var keyboard = KeyboardModel()
    @Environment(\.scenePhase) private var phase

    init() {
        // (For pictures from the simulator: what `-show` asks to see on the Mac page stands in for the choices
        // kept, for this launch only. An ordinary launch asks for nothing.)
        UserDefaults.standard.register(defaults: Prefs.posed(UserDefaults.standard.string(forKey: "show")))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(hub)
                .environmentObject(keyboard)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, now in
                    // The lines to the Mac Pro stay up while the app is only covered for a moment (Control Centre,
                    // a call coming in): they end when it leaves the screen, and what it held there is let go.
                    if now == .active { hub.start() } else if now == .background { keyboard.letGo(); hub.stop() }
                }
                .onAppear { keyboard.hub = hub; hub.start() }
                .onChange(of: hub.state.typing) { _, box in keyboard.update(box) }
                // Whether the Mac Pro is there, and whether it's locked: the keyboard panel asks for its password
                // when it's both (PasswordOffer.swift says when, so a line that comes and goes doesn't ask twice).
                .onChange(of: hub.online) { _, _ in keyboard.lock(online: hub.online, locked: hub.state.locked == true) }
                .onChange(of: hub.state.locked == true) { _, _ in keyboard.lock(online: hub.online, locked: hub.state.locked == true) }
        }
    }
}

/// The tabs, for the Mac Pro: Mac (its trackpad, where the app opens), Watch, Commands and Settings, and Search
/// on its own.
struct RootView: View {
    // (`-tab commands` opens on another tab: for looking at each in the simulator.)
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "mac"
    @State private var opened: Item?
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        ZStack {
        TabView(selection: $tab) {
            Tab("Mac", systemImage: "desktopcomputer", value: "mac") { TrackpadView() }
            Tab("Watch", systemImage: "play.tv.fill", value: "watch") { WatchView(open: { opened = $0 }) }
            Tab("Commands", systemImage: "command", value: "commands") { CommandsView() }
            Tab("Settings", systemImage: "gearshape.fill", value: "settings") { SettingsView(reach: hub.reach) }
            Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { SearchView(open: { opened = $0 }) }
        }
        .tint(Look.ice)
        // The pages stay put when a keyboard comes up; only the typing panel rises above it.
        .ignoresSafeArea(.keyboard)
            KeyboardPanel()
        }
        // Each key and command touched is felt, whichever page it's on.
        .sensoryFeedback(.impact(weight: .light), trigger: keyboard.struck)
        .sheet(item: $opened) { t in
            // (What was put on is watched from the Mac page: its trackpad, with the film's own on Commands.)
            TitleSheet(item: t) { tab = "mac" }.environmentObject(hub)
        }
    }
}

/// Whether the Mac Pro is there: a small glass chip, which opens the Mac Pro's sheet. Beside it on the Mac page,
/// while the Mac Pro is there, the Wake Display button: the Mac Pro looks for a screen that came back on showing
/// nothing and sends it the picture afresh (DisplayWake.swift). Then the modifier keys that are down on the Mac
/// Pro, for one key or click or until they're tapped again (the next command on any page goes with them; a tap
/// lets them go; MacKeys.swift words it), and Update when there's a newer build of this app.
struct StatusChip: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Whether the Wake Display button stands beside the chip: on the Mac page it does.
    var wake = false
    @State private var showing = false
    // (`-wake show` stands the button there with no Mac Pro to ask: for pictures from the simulator,
    // remote-ios/shots.sh.)
    private let posed = UserDefaults.standard.string(forKey: "wake") != nil

    var body: some View {
        HStack(spacing: 8) {
            Button { showing = true } label: { chip }
                .buttonStyle(PressScale())
            if waker { wakeButton }
            if let down = keyboard.modifiers.said {
                Button { keyboard.letGo() } label: {
                    Text(down.shown).font(.footnote.weight(.bold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(.black)
                        .background(Capsule().fill(Look.cyan))
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(down.spoken)
                .accessibilityHint("Lets go")
                .transition(.scale.combined(with: .opacity))
            }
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
        .animation(.spring(response: 0.35), value: keyboard.modifiers.said?.shown)
        .animation(.spring(response: 0.35), value: [waker, wordy, keyboard.waking, keyboard.noDisplay])
        .sheet(isPresented: $showing) {
            MacProSheet(reach: hub.reach).environmentObject(hub).environmentObject(keyboard)
        }
        // (Asked from the chip with the button beside it only: there's one on every page.)
        .confirmationDialog("The Mac Pro doesn't see the TV", isPresented: wake ? $keyboard.napOffered : .constant(false),
                            titleVisibility: .visible) {
            Button("Sleep and Wake") { keyboard.napDisplay() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("With the TV on and set to the Mac Pro, putting the Mac Pro to sleep and waking it makes it look again. It takes about a minute.")
        }
        .alert("The Mac Pro is still asleep", isPresented: wake ? $keyboard.napStuck : .constant(false)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Press a key on its keyboard to wake it.")
        }
    }

    private var chip: some View {
        HStack(spacing: 7) {
            Circle().fill(standing.level.colour).frame(width: 7, height: 7)
            Text(standing.words).font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .animation(.easeInOut(duration: 0.3), value: standing.words)
    }

    private var standing: Standing {
        return Standing.of(configured: hub.configured, settled: hub.settled, reached: hub.reached, online: hub.online, locked: hub.state.locked == true)
    }

    /// Whether the Wake Display button is there: where it's wanted, while there's a Mac Pro to ask.
    private var waker: Bool {
        return wake && (hub.online || posed)
    }

    /// Whether the button has room for its words: it has while it shares the row with the plain chip alone. Once
    /// a modifier's chip or Update is there too, or the chip says more (the Mac Pro is locked), or the phone's
    /// text is set very large, it's its sun only: on the narrowest iPhone the words would be cut short.
    private var wordy: Bool {
        return keyboard.modifiers.said == nil && hub.update == nil && hub.state.locked != true && typeSize <= .xLarge
    }

    /// The Wake Display button, in the sheet's own words and with its sun (KeyboardModel.wakeDisplay carries it
    /// out). It waits, dimmed, while a screen is given time to show the picture, and then says for a moment when
    /// the Mac Pro saw no screen at all: no tap brings a picture then, it's the cable or the screen.
    private var wakeButton: some View {
        Button { keyboard.wakeDisplay() } label: {
            wakeLabel.font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(.white)
                .contentShape(Capsule())
                .glassEffect(Glass.regular.interactive(), in: .capsule)
        }
        .buttonStyle(PressScale())
        .disabled(keyboard.waking)
        .opacity(keyboard.waking ? 0.55 : 1)
        .accessibilityLabel(keyboard.waking ? "Waking the display" : keyboard.noDisplay ? "The Mac Pro found no display" : "Wake Display")
        .accessibilityHint("Sends the Mac Pro's picture to its screen again")
        .transition(.scale.combined(with: .opacity))
    }

    // (The sun is set in the text, so the button is as tall as the chip beside it whatever the sun's own height.)
    private var wakeLabel: Text {
        if keyboard.noDisplay {
            let sign = Image(systemName: "exclamationmark.triangle.fill")
            return wordy ? Text("\(sign) No Display") : Text(sign)
        }
        let sun = Image(systemName: "sun.max.fill")
        if !wordy { return Text(sun) }
        return keyboard.waking ? Text("\(sun) Waking…") : Text("\(sun) Wake Display")
    }
}

extension Standing.Level {
    /// The dot beside the news: green when it's good, orange while it's waited for, red when it's bad.
    var colour: Color {
        switch self {
        case .good: return .green
        case .waiting: return .orange
        case .bad: return .red
        }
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

/// The app's text field: a capsule, saying what it's for until something's typed, with a key that empties it.
/// [symbol] stands before the text (the search's glass); [submit] is its keyboard's last key, and [onSubmit] what
/// that key does.
struct CapsuleField: View {
    @Binding var text: String
    var prompt: String
    var symbol: String? = nil
    var submit: SubmitLabel = .done
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(.secondary))
                .font(.body)
                .focused(focused)
                .submitLabel(submit)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 16).frame(height: 48)
        .background(Capsule().fill(.white.opacity(0.1)))
    }
}

/// This app's build, as its own bundle numbers it.
func ownBuild() -> String {
    return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
}

func remaining(_ pos: Double?, _ dur: Double?) -> String {
    let left = max(0, (dur ?? 0) - (pos ?? 0))
    let m = Int(left / 60)
    return m >= 60 ? "\(m / 60)h \(m % 60)m left" : "\(max(1, m))m left"
}
