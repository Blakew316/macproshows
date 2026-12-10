import SwiftUI

/// The phone's keyboard, as an Apple TV brings it up: only while a text box on the Mac Pro has the focus (Woodruff
/// Watch's search, or another app's box), filled with what's in it, each change sent at once; it goes when the box
/// does. The keyboard button on the Mac page opens it by hand: then it types where the Mac Pro's cursor is. Under
/// its field are the keys an iPhone's keyboard hasn't and typing wants (KeyCaps.swift): Escape and a Mac's
/// modifiers, Tab and the arrows. When the Mac Pro is locked the same panel asks for its password instead
/// (Unlock.swift).
///
/// The modifier keys are held here for the whole app: the trackpad's bottom edge has the same four, the Commands
/// page's keys and commands go with whichever are down, and a click on the trackpad does too. The Mac page's Wake
/// Display button is carried out here as well (wakeDisplay).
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
    @Published private(set) var modifiers = Modifiers()
    /// Counts the keys and commands touched (the phone taps under the finger for each).
    @Published private(set) var struck = 0
    @Published private(set) var unlocking = Unlocking.asking
    /// Goes up each time the password is asked for: the field takes the keyboard again when the panel was up
    /// already (opened under the Mac Pro's sheet, where no keyboard comes).
    @Published private(set) var asked = 0
    /// The Wake Display button was tapped, and a screen is still being given time to show the picture: it waits.
    @Published private(set) var waking = false
    /// The Mac Pro looked for its screens after the last tap and saw none: the button says so for a moment.
    @Published private(set) var noDisplay = false
    /// It saw none, and can be put to sleep and woken so that it finds its screen afresh: that's being offered.
    @Published var napOffered = false
    /// It was put to sleep for that and didn't come back: it's asleep, and that's being said.
    @Published var napStuck = false
    private var nap: DisplayNap?
    private var napTimer: Timer?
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
        label = hub?.state.typing?.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Type on the Mac Pro"
        text = byHand ? "" : (hub?.state.typing?.text ?? "")
        sent = text
        show(true)
    }

    func changed(_ now: String) {
        guard let hub, mode == .typing, now != sent else { return }
        if modifiers.any {
            // With a modifier down a letter is a shortcut: struck, and never left in the field.
            let batch = Strokes.typed(from: sent, to: now, mods: used())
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
        let mods = used()
        hub?.send(mods.isEmpty ? ["op": "key", "key": "return"] : ["op": "key", "key": "return", "mods": mods])
        close()
    }

    func close() {
        if mode == .typing, hub?.state.typing != nil { putAwayFor = hub?.state.typing?.label ?? "" }
        // A modifier down for one key goes with the panel; the ones held stay held (the trackpad clicks with them).
        _ = used()
        show(false)
    }

    // MARK: The Mac's own keys and commands

    /// The modifiers a key, a command or a click goes with. Those down for that one only are let go, on the Mac
    /// Pro too (which had them down meanwhile: Modifiers.kept).
    private func used() -> [String] {
        let with = modifiers.strike()
        hub?.hold(mods: modifiers.kept)
        return with
    }

    /// A key, struck with the modifiers that are down.
    func strike(_ key: MacKey) {
        hub?.send(MacKeys.command(key, mods: used()))
        struck += 1
        typeAtCursor()
    }

    /// A command from the Commands page or the Mac page's strip, with any modifier that's down besides its own
    /// (Shift, to go back through the apps).
    func run(_ command: MacCommand) {
        // (A lock this phone asks for isn't one to ask the password for straight after.)
        if command.putsAway { puttingAway() }
        hub?.send(command.command(with: used()))
        struck += 1
        typeAtCursor()
    }

    /// Plays or pauses: the film Woodruff Watch is showing, or with Space whatever else has the keys (a film in
    /// a browser).
    func play() {
        hub?.send(hub?.state.playing == true ? ["op": "toggle"] : ["op": "key", "key": "space"])
        struck += 1
    }

    func tap(_ modifier: Modifier) {
        modifiers.tap(modifier, at: ProcessInfo.processInfo.systemUptime)
        struck += 1
        hub?.hold(mods: modifiers.kept)
    }

    /// The trackpad clicked, or let go of what it dragged: a modifier that was down for that one click is let go.
    func clicked() {
        guard modifiers.kept != modifiers.held else { return }
        _ = used()
    }

    /// Every modifier let go, on the Mac Pro too.
    func letGo() {
        modifiers.clear()
        hub?.hold(mods: [])
    }

    /// Stands as the launch asks, for pictures from the simulator (remote-ios/shots.sh): `-keys up` with the panel
    /// opened by hand, `-armed command` with that modifier down for one key, `-held shift` with that one held.
    func pose(_ asked: UserDefaults = .standard) {
        if asked.string(forKey: "keys") != nil { openByHand() }
        if let armed = asked.string(forKey: "armed").flatMap(Modifier.init(rawValue:)) { tap(armed) }
        if let held = asked.string(forKey: "held").flatMap(Modifier.init(rawValue:)) { tap(held); tap(held) }
    }

    /// From here on the panel's field types where the Mac Pro's cursor is: a key or a command has changed things
    /// there, and the field's copy of the box is no longer what's in it.
    private func typeAtCursor() {
        guard showing, mode == .typing, !byHand else { return }
        byHand = true
        label = "Type on the Mac Pro"
        text = ""
        sent = ""
    }

    // MARK: The Mac Pro's display

    /// The Mac page's Wake Display button: the Mac Pro is asked to send its picture afresh, for a screen that came
    /// back on showing nothing (DisplayWake.swift says with what, and when). Until that screen has had time to
    /// show it, another tap asks nothing more. A Mac Pro that looked for its screens and sees none has that said
    /// on the button for a moment. Should the Mac Pro lock when its display goes out, the panel asks for its
    /// password as for any other lock: whoever wants the picture wants in.
    func wakeDisplay() {
        guard !waking, let hub else { return }
        let asleep = hub.state.asleep
        let looks = DisplayWake.looks(screens: hub.state.screens)
        waking = true
        noDisplay = false
        struck += 1
        for step in DisplayWake.steps(asleep: asleep, looks: looks) {
            DispatchQueue.main.asyncAfter(deadline: .now() + step.after) { [weak hub] in hub?.send(["op": step.op]) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + DisplayWake.length(asleep: asleep, looks: looks)) { [weak self] in
            guard let self else { return }
            self.waking = false
            guard looks, DisplayWake.missed(screens: self.hub?.state.screens) else { return }
            self.sayNoDisplay()
            // It looked and sees none: what's left is to put it to sleep and wake it, if it can be woken from here.
            if let hub = self.hub, hub.online, DisplayNap.offered(womp: hub.state.womp, screens: hub.state.screens) {
                self.napOffered = true
            }
        }
    }

    private func sayNoDisplay() {
        noDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + DisplayWake.telling) { [weak self] in self?.noDisplay = false }
    }

    /// What's offered when the Mac Pro looked and sees no screen at all, once it's agreed to: the Mac Pro is put
    /// to sleep and woken, and waking it finds what's plugged into it afresh (DisplayNap says what's done when).
    /// The Mac Studio wakes it; then its display is lit and it looks. The button waits all the while. A Mac Pro
    /// that doesn't come back is asleep, and that's said: a key on its own keyboard wakes it.
    func napDisplay() {
        guard !waking, nap == nil, let hub else { return }
        waking = true
        noDisplay = false
        struck += 1
        nap = DisplayNap()
        let began = ProcessInfo.processInfo.systemUptime
        // (The phone's own screen stays on meanwhile: were it to lock, nobody would call the Mac Pro back.)
        UIApplication.shared.isIdleTimerDisabled = true
        hub.send(["op": "sleep"])
        napTimer?.invalidate()
        napTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.napStep(since: began) }
    }

    private func napStep(since began: Double) {
        guard let hub, var going = nap else { napEnded(); return }
        let doing = going.next(at: ProcessInfo.processInfo.systemUptime - began, there: hub.online, screens: hub.state.screens)
        nap = going
        switch doing {
        case .wait: break
        case .call: hub.wake { _ in }
        case .light:
            hub.send(["op": "wake"])
            DispatchQueue.main.asyncAfter(deadline: .now() + DisplayNap.lit) { [weak hub] in hub?.send(["op": "displayWake"]) }
        case .found: napEnded()
        case .missed: napEnded(); sayNoDisplay()
        case .stuck: napEnded(); napStuck = true
        }
    }

    private func napEnded() {
        napTimer?.invalidate()
        napTimer = nil
        nap = nil
        waking = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: The Mac Pro's password

    /// The Mac Pro as it stands: there or not ([online]), its screen [locked] or not. There and locked, the panel
    /// asks for its password when PasswordOffer says it's the moment (once for each time it locks; Done puts it
    /// away until the next), unless Settings has that turned off. There and unlocked, the panel for it goes.
    func lock(online: Bool, locked: Bool) {
        // (The moment is counted either way: with the asking turned back on, it's the next lock that asks.)
        let moment = offer.ask(there: online, locked: locked, at: Date().timeIntervalSinceReferenceDate)
        if moment && Prefs.asksPassword() { openUnlock() }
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
/// it, and under them the keys an iPhone's keyboard hasn't, in two rows of five: Escape and the modifiers, then Tab
/// and the arrows. Every other key and shortcut is on the Commands page. The Mac Pro's password instead, when it's
/// locked.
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
                            CapsuleField(text: $keyboard.text, prompt: keyboard.label, submit: .go, focused: $focused) {
                                keyboard.submit()
                            }
                            .onChange(of: keyboard.text) { _, now in keyboard.changed(now) }
                            done
                        }
                        VStack(spacing: KeyCap.gap) {
                            ModifierRow()
                            KeyRow(keys: MacKeys.typing)
                        }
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
}
