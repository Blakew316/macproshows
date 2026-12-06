import SwiftUI

/// The keyboard panel when the Mac Pro is locked: its password, typed here and sent to its locked screen, where
/// the Mac Pro's helper types it. It's kept nowhere on the phone: the field is emptied as it's sent.
struct UnlockField: View {
    @EnvironmentObject var keyboard: KeyboardModel
    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Unlock the Mac Pro").font(.title3.bold())
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                SecureField("Password", text: $password)
                    .font(.title3)
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit { send() }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .background(Capsule().fill(.white.opacity(0.1)))
            switch keyboard.unlocking {
            case .asking:
                EmptyView()
            case .sent:
                HStack(spacing: 10) { ProgressView(); Text("Unlocking").foregroundStyle(.secondary) }
            case .failed:
                Text("The Mac Pro is still locked. Try the password again.").foregroundStyle(.secondary)
            }
        }
        .onAppear { focused = true }
        .onChange(of: keyboard.asked) { _, _ in focused = true }
    }

    private func send() {
        guard !password.isEmpty else { return }
        keyboard.unlock(password)
        password = ""
    }
}
