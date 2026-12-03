import SwiftUI

/// The phone's keyboard, as an Apple TV brings it up: only while a text box on the Mac Pro has the focus (Woodruff
/// Watch's search, or another app's box), filled with what's in it, each change sent at once; it goes when the box
/// does. The keyboard key on the remote opens it by hand: then it types where the Mac Pro's cursor is, and has the
/// keys an iPhone's keyboard hasn't under its field (MacKeyRows.swift): a Mac's modifiers, and a page of its
/// other keys, of shortcuts, of media keys or of F1 to F12. When the Mac Pro is locked the same panel asks for its
/// password instead (Unlock.swift).
final class KeyboardModel: ObservableObject {
    /// What the panel is for: typing on the Mac Pro, or its password when it's locked.
    enum Mode { case typing, unlock }
    /// How the password stands: asked for, sent, or sent and the Mac Pro still locked a while later.
    enum Unlocking { case asking, sent, failed }

    @Published var showing = false
    @Published var text = ""
    @Published var label = ""
    @Published private(set) var byHand = false
    @Published private(set) var mode = Mode.typing
    /// The Mac's own keys are shown under the field.
    @Published var keys = false
    /// The page of them that's up, under the modifiers. It's kept from one opening of the panel to the next.
    @Published var page = KeyPage.keys
    @Published private(set) var modifiers = Modifiers()
    /// Counts the keys touched on the Mac rows (the phone taps under the finger for each).
    @Published private(set) var struck = 0
    @Published private(set) var unlocking = Unlocking.asking
    /// Goes up each time the password is asked for: the field takes the keyboard again when the panel was up
    /// already (opened under the Mac Pro's sheet, where no keyboard comes).
    @Published private(set) var asked = 0
    weak var hub: Hub?
    /// The box it was put away for (Done), so it doesn't come straight back for the same one.
    private var putAwayFor: String?
    private var sent = ""
    /// When the panel asks for the password by itself.
    private var offer = PasswordOffer()
    private var unlockTry = 0

    private func show(_ on: Bool) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showing = on }
    }

    /// The Mac Pro's text box, as its state says.
    func update(_ box: TypingBox?) {
        guard let box else {
            putAwayFor = nil
            if showing && mode == .typing && !byHand { show(false) }
            return
        }
        let key = box.label ?? ""
        // (Not at its locked screen: there the panel is for the password.)
        guard !showing, putAwayFor != key, hub?.state.locked != true else { return }
        mode = .typing
        byHand = false
        keys = false
        label = key.isEmpty ? "Type on the Mac Pro" : key
        text = box.text ?? ""
        sent = text
        show(true)
    }

    func openByHand() {
        // (At the locked screen what's typed is the password: the panel that hides it.)
        if hub?.online == true, hub?.state.locked == true { openUnlock(); return }
        mode = .typing
        byHand = hub?.state.typing == nil
        keys = true
        label = hub?.state.typing?.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Type on the Mac Pro"
        text = byHand ? "" : (hub?.state.typing?.text ?? "")
        sent = text
        show(true)
    }

    func changed(_ now: String) {
        guard let hub, mode == .typing, now != sent else { return }
        if modifiers.any {
            // With a modifier down a letter is a shortcut: struck, and never left in the field.
            let batch = Strokes.typed(from: sent, to: now, mods: modifiers.strike())
            if !batch.isEmpty { hub.send(["batch": batch]) }
            if byHand { text = sent } else { typeAtCursor() }
            return
        }
        if byHand {
            // Where the cursor is: what was taken away deleted, what was added typed.
            let batch = Strokes.typed(from: sent, to: now, mods: [])
            if !batch.isEmpty { hub.send(["batch": batch]) }
        } else {
            hub.send(["op": "setText", "text": now])
        }
        sent = now
    }

    func submit() {
        let mods = modifiers.strike()
        hub?.send(mods.isEmpty ? ["op": "key", "key": "return"] : ["op": "key", "key": "return", "mods": mods])
        close()
    }

    func close() {
        if mode == .typing, hub?.state.typing != nil { putAwayFor = hub?.state.typing?.label ?? "" }
        // A modifier down for one key goes with the panel; the ones held stay held (the trackpad clicks with them).
        _ = modifiers.strike()
        show(false)
    }

    // MARK: The Mac's own keys

    /// A key on the Mac pages, struck with the modifiers that are down.
    func strike(_ key: MacKey) {
        hub?.send(MacKeys.command(key, mods: modifiers.strike()))
        struck += 1
        // (The media keys change nothing in a text box.)
        if !MacKeys.media.joined().contains(key) { typeAtCursor() }
    }

    /// A shortcut, with any modifier that's down besides its own (Shift, to go back through the apps).
    func strike(_ shortcut: Shortcut) {
        let down = Set(shortcut.mods.map { $0.rawValue } + modifiers.strike())
        var command = shortcut.command
        command["mods"] = Modifier.allCases.map { $0.rawValue }.filter(down.contains)
        hub?.send(command)
        struck += 1
        typeAtCursor()
    }

    func tap(_ modifier: Modifier) {
        modifiers.tap(modifier, at: ProcessInfo.processInfo.systemUptime)
        struck += 1
        hub?.hold(mods: modifiers.held)
    }

    /// Every modifier let go, on the Mac Pro too.
    func letGo() {
        modifiers.clear()
        hub?.hold(mods: [])
    }

    /// Opens the panel as the launch asks, for pictures from the simulator (remote-ios/shots.sh): `-keys media` on
    /// that page of the Mac keys, `-keys field` with the keys put away; `-armed command` with that modifier down
    /// for one key, `-held shift` with that one held. Without `-keys` nothing is opened.
    func pose(_ asked: UserDefaults = .standard) {
        guard let keys = asked.string(forKey: "keys") else { return }
        openByHand()
        if let page = KeyPage(rawValue: keys) { self.page = page } else { self.keys = false }
        if let armed = asked.string(forKey: "armed").flatMap(Modifier.init(rawValue:)) { tap(armed) }
        if let held = asked.string(forKey: "held").flatMap(Modifier.init(rawValue:)) { tap(held); tap(held) }
    }

    /// From here on the field types where the Mac Pro's cursor is: a key or a shortcut has changed things there,
    /// and the field's copy of the box is no longer what's in it.
    private func typeAtCursor() {
        guard !byHand else { return }
        byHand = true
        label = "Type on the Mac Pro"
        text = ""
        sent = ""
    }

    // MARK: The Mac Pro's password

    /// The Mac Pro as it stands: there or not ([online]), its screen [locked] or not. There and locked, the panel
    /// asks for its password when PasswordOffer says it's the moment (once for each time it locks; Done puts it
    /// away until the next). There and unlocked, the panel for it goes.
    func lock(online: Bool, locked: Bool) {
        if offer.ask(there: online, locked: locked, at: Date().timeIntervalSinceReferenceDate) { openUnlock() }
        guard online, !locked else { return }
        unlockTry += 1
        if showing && mode == .unlock { show(false) }
    }

    /// This phone is about to lock the Mac Pro, put its display out or put it to sleep: the lock that follows
    /// isn't one to ask the password for.
    func puttingAway() {
        offer.phoneLocked(at: Date().timeIntervalSinceReferenceDate)
    }

    func openUnlock() {
        mode = .unlock
        unlocking = .asking
        asked += 1
        show(true)
    }

    /// Sends [password] to the Mac Pro's locked screen. It's kept nowhere here. If the Mac Pro is still locked a
    /// while later, the panel says so.
    func unlock(_ password: String) {
        guard let hub, !password.isEmpty else { return }
        hub.unlock(password)
        unlocking = .sent
        unlockTry += 1
        let mine = unlockTry
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, mine == self.unlockTry, self.hub?.state.locked == true else { return }
            self.unlocking = .failed
        }
    }
}

/// The panel over the keyboard: the field (it says what it types into until something's typed) with Done beside
/// it, and under them the Mac's own keys when they're wanted (MacKeyRows.swift), or one key that brings them. The
/// Mac Pro's password instead, when it's locked.
struct KeyboardPanel: View {
    @EnvironmentObject var keyboard: KeyboardModel
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            if keyboard.showing {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { keyboard.close() }
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 12) {
                    if keyboard.mode == .unlock {
                        HStack(spacing: 16) {
                            Label("Mac Pro", systemImage: "desktopcomputer").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            done
                        }
                        UnlockField()
                    } else {
                        HStack(spacing: 14) {
                            field
                            done
                        }
                        if keyboard.keys { MacKeyRows() } else { bringKeys }
                    }
                }
                .padding(20)
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onAppear { focused = true }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: keyboard.showing)
        .onAppear { keyboard.pose() }
    }

    private var done: some View {
        Button("Done") { keyboard.close() }.font(.headline).foregroundStyle(Look.ice)
    }

    private var field: some View {
        HStack(spacing: 10) {
            TextField("", text: $keyboard.text, prompt: Text(keyboard.label).foregroundStyle(.secondary))
                .font(.body)
                .focused($focused)
                .submitLabel(.go)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { keyboard.submit() }
                .onChange(of: keyboard.text) { _, now in keyboard.changed(now) }
            if !keyboard.text.isEmpty {
                Button { keyboard.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 16).frame(height: 48)
        .background(Capsule().fill(.white.opacity(0.1)))
    }

    /// The Mac's keys aren't up (the panel came by itself, for a text box on the Mac Pro): the one key that brings
    /// them, drawn as the app's chips are.
    private var bringKeys: some View {
        Button { withAnimation(.snappy) { keyboard.keys = true } } label: {
            Label("Mac keys", systemImage: "command").font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(height: 36)
                .foregroundStyle(.white)
                .background(Capsule().fill(.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
    }
}
