import SwiftUI

/// The phone's keyboard, as an Apple TV brings it up: only while a text box on the Mac Pro has the focus (Woodruff
/// Watch's search, or another app's box), filled with what's in it, each change sent at once; it goes when the box
/// does. The keyboard key on the remote opens it by hand (then it types where the Mac Pro's cursor is).
final class KeyboardModel: ObservableObject {
    @Published var showing = false
    @Published var text = ""
    @Published var label = ""
    @Published private(set) var byHand = false
    weak var hub: Hub?
    /// The box it was put away for (Done), so it doesn't come straight back for the same one.
    private var putAwayFor: String?
    private var sent = ""

    /// The Mac Pro's text box, as its state says.
    func update(_ box: TypingBox?) {
        guard let box else {
            putAwayFor = nil
            if showing && !byHand { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showing = false } }
            return
        }
        let key = box.label ?? ""
        guard !showing, putAwayFor != key else { return }
        byHand = false
        label = key.isEmpty ? "Type on the Mac Pro" : key
        text = box.text ?? ""
        sent = text
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showing = true }
    }

    func openByHand() {
        byHand = hub?.state.typing == nil
        label = hub?.state.typing?.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Type on the Mac Pro"
        text = byHand ? "" : (hub?.state.typing?.text ?? "")
        sent = text
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showing = true }
    }

    func changed(_ now: String) {
        guard let hub else { return }
        if byHand {
            // Where the cursor is: what was taken away deleted, what was added typed.
            let same = zip(sent, now).prefix { $0 == $1 }.count
            let gone = sent.count - same
            var batch: [[String: Any]] = Array(repeating: ["op": "key", "key": "delete"], count: gone)
            let added = String(now.dropFirst(same))
            if !added.isEmpty { batch.append(["op": "type", "text": added]) }
            if !batch.isEmpty { hub.send(["batch": batch]) }
        } else {
            hub.send(["op": "setText", "text": now])
        }
        sent = now
    }

    func submit() {
        hub?.send(["op": "key", "key": "return"])
        close()
    }

    func close() {
        if !byHand { putAwayFor = hub?.state.typing?.label ?? "" }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showing = false }
    }
}

/// The panel over the keyboard: what the box is, the text, Done.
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
                    HStack {
                        Label("Mac Pro", systemImage: "desktopcomputer").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Done") { keyboard.close() }.font(.headline).foregroundStyle(Look.ice)
                    }
                    Text(keyboard.label).font(.title3.bold())
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("", text: $keyboard.text)
                            .font(.title3)
                            .focused($focused)
                            .submitLabel(.go)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit { keyboard.submit() }
                            .onChange(of: keyboard.text) { _, now in keyboard.changed(now) }
                        if !keyboard.text.isEmpty {
                            Button { keyboard.text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.horizontal, 16).frame(height: 52)
                    .background(Capsule().fill(.white.opacity(0.1)))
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
    }
}
