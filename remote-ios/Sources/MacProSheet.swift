import SwiftUI

/// The Mac Pro itself, behind the status chip: how it's reached just now, and what can be asked of the machine
/// from here (its password when it's locked, waking it, locking it, its display off, sleep, keeping it awake).
/// Laid out the way a film's sheet is (TitleSheet, Watch.swift).
struct MacProSheet: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel
    @ObservedObject var reach: Reach
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    /// The Mac Studio is being asked to wake it, and hasn't answered yet.
    @State private var calling = false
    /// Whether the Mac Studio's call to wake it went out; nil until it's asked.
    @State private var called: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Mac Pro").font(.system(size: 32, weight: .heavy))
                Text(line).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if hub.online { there } else { away }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 30)
        }
        .background(Color(white: 0.07))
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large])
        // (What the Mac Studio said of an earlier call isn't news once the Mac Pro is back.)
        .onChange(of: hub.online) { _, on in if on { called = nil } }
        .confirmationDialog("Put the Mac Pro to sleep?", isPresented: $asking, titleVisibility: .visible) {
            Button("Sleep", role: .destructive) { keyboard.puttingAway(); hub.send(["op": "sleep"]) }
        } message: {
            Text(hub.state.womp == true ? "Wake it from here when it's wanted again."
                                        : "It isn't set to wake for network access, so it can't be woken from here.")
        }
    }

    private var locked: Bool { hub.state.locked == true }

    /// How it's reached, and how long a ping takes there and back.
    private var line: String {
        if !hub.configured { return "This build has no remote key" }
        if !hub.online { return hub.reached ? "Not answering" : "No connection to the Mac Studio" }
        return [reach.way.words, reach.delay.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var awake: Binding<Bool> {
        Binding(get: { hub.state.stayAwake == true }, set: { hub.send(["op": "stayAwake", "on": $0]) })
    }

    /// The Mac Pro is there.
    @ViewBuilder private var there: some View {
        if hub.state.build == nil {
            // (The app there before this one says nothing of its build, and knows none of what's below.)
            Text("Woodruff Watch on the Mac Pro is an older build. It updates itself within a few minutes; then it can be locked, woken and unlocked from here.")
                .foregroundStyle(.secondary)
        } else {
            machine
        }
    }

    /// What can be asked of the machine, and what's known of it.
    @ViewBuilder private var machine: some View {
        VStack(spacing: 10) {
            if locked {
                wide("Unlock", "lock.open.fill", main: true) {
                    dismiss()
                    // (Once the sheet has gone: under it, the panel's keyboard doesn't come up.)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { keyboard.openUnlock() }
                }
            }
            if hub.state.asleep == true {
                wide("Wake Display", "sun.max.fill", main: !locked) { hub.send(["op": "wake"]) }
            } else {
                wide("Turn Display Off", "moon.fill", main: false) { keyboard.puttingAway(); hub.send(["op": "displaySleep"]) }
            }
            if !locked { wide("Lock Screen", "lock.fill", main: false) { keyboard.puttingAway(); hub.send(["op": "lock"]) } }
            wide("Sleep", "powersleep", main: false) { asking = true }
        }
        .padding(.vertical, 6)
        Toggle(isOn: awake) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Keep the Mac Pro awake").font(.body.weight(.semibold))
                Text("It won't go to sleep by itself, so the phone always finds it. Its display still sleeps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(Look.cyan)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))
        VStack(spacing: 8) {
            fact("Screen", [locked ? "Locked" : "Unlocked", hub.state.asleep == true ? "display off" : nil].compactMap { $0 }.joined(separator: " · "))
            if let app = hub.state.app { fact("In front", app) }
            fact("Pointer and keys", hub.state.control == true ? "Allowed" : hub.state.pointer == true ? "Pointer only" : "Not allowed yet")
            if let wakes = hub.state.womp { fact("Wakes for the network", wakes ? "Yes" : "No") }
            if let build = hub.state.build { fact("Builds", "Woodruff Watch \(build) · Remote \(mine)") }
        }
        .padding(.top, 6)
        if hub.state.control != true {
            Text("The Mac's own keys (Command, the top row) need its Accessibility permission for Woodruff Watch Control, given once on the Mac Pro.")
                .foregroundStyle(.secondary)
            PillButton(title: "Show It on the Mac Pro", main: false) { hub.send(["op": "permission"]) }
        }
        if hub.state.womp == false {
            Text("To wake it from here after it sleeps, turn on Wake for network access in Energy Saver on the Mac Pro.")
                .foregroundStyle(.secondary)
            PillButton(title: "Show Energy Saver on the Mac Pro", main: false) { hub.send(["op": "energy"]) }
        }
    }

    /// It isn't: asleep, off, or its app closed.
    @ViewBuilder private var away: some View {
        if hub.configured && !hub.reached {
            // (It's the Mac Studio that wakes it: with no word from the Mac Studio there's nothing to offer.)
            Text("Nothing gets to the Mac Pro from here just now: the Mac Studio, which wakes it and passes things on to it, isn't answering. Check this phone's connection.")
                .foregroundStyle(.secondary)
        } else if hub.configured {
            VStack(spacing: 10) {
                wide("Wake Mac Pro", "power", main: true) {
                    calling = true
                    called = nil
                    hub.wake { calling = false; called = $0 }
                }
                .disabled(calling)
            }
            .padding(.vertical, 6)
            if calling {
                HStack(spacing: 10) { ProgressView(); Text("Calling the Mac Pro").foregroundStyle(.secondary) }
            } else if let called {
                Text(called ? "The Mac Studio called it on the home network. Give it a few seconds."
                            : "The Mac Studio couldn't call it.").foregroundStyle(.secondary)
            }
            Text("It's asleep or off, or Woodruff Watch isn't open on it. Only a Mac Pro that's asleep, and set to wake for network access, wakes from here.")
                .foregroundStyle(.secondary)
        }
    }

    /// This app's build.
    private var mine: String {
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    /// One thing known of the Mac Pro, as a row of the sheet.
    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 14) {
            Text(name).font(.body.weight(.semibold))
            Spacer()
            Text(value).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))
    }

    /// A wide button, as a film's sheet draws its own: white for the one that matters most.
    private func wide(_ title: String, _ symbol: String, main: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity).frame(height: 52)
                .foregroundStyle(main ? .black : .white)
                .background(Capsule().fill(main ? Color.white : Color.white.opacity(0.12)))
        }
        .buttonStyle(PressScale(scale: 0.97))
    }
}
