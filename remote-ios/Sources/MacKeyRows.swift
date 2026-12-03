import SwiftUI

/// A key on the panel's Mac rows, drawn as the app's chips are (the seasons' in a show's sheet): filled, with a
/// dark face, when it's down.
struct KeyChip: View {
    var symbol: String? = nil
    var word: String? = nil
    /// As it's read out, and what's said of how it stands ("Held").
    var spoken: String
    var value = ""
    var fill = Color.white.opacity(0.1)
    var dark = false
    /// As wide as its row allows (the modifiers' row), not as its face needs.
    var stretch = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol) } else { Text(word ?? "") }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, stretch ? 0 : 16)
            .frame(maxWidth: stretch ? .infinity : nil)
            .frame(height: 36)
            .foregroundStyle(dark ? Color.black : Color.white)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
        .accessibilityLabel(spoken)
        .accessibilityValue(value)
    }
}

/// The keys an iPhone's keyboard hasn't, under the panel's field: a Mac's top row (its media keys, or F1 to F12
/// with fn), the modifiers with Tab and Delete, then the arrows and the shortcuts. A modifier tapped once goes
/// with the next key only (white); tapped twice quickly it's held on the Mac Pro until it's tapped again, so the
/// trackpad can Command-click (the Mac Pro's blue).
struct MacKeyRows: View {
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(MacKeys.escape)
                    ForEach(MacKeys.top(fn: keyboard.fn)) { key in chip(key) }
                }
            }
            HStack(spacing: 8) {
                KeyChip(word: "fn", spoken: "Function", value: keyboard.fn ? "On" : "",
                        fill: keyboard.fn ? Color.white : Color.white.opacity(0.1), dark: keyboard.fn, stretch: true) { keyboard.tapFn() }
                ForEach(Modifier.allCases, id: \.self) { modifier in held(modifier) }
                ForEach(MacKeys.editing(fn: keyboard.fn)) { key in chip(key, stretch: true) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MacKeys.arrows(fn: keyboard.fn)) { key in chip(key) }
                    ForEach(MacKeys.shortcuts) { shortcut in
                        KeyChip(word: "\(shortcut.title)  \(shortcut.marks)", spoken: shortcut.title) { keyboard.strike(shortcut) }
                    }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: keyboard.struck)
    }

    private func chip(_ key: MacKey, stretch: Bool = false) -> some View {
        KeyChip(symbol: key.symbol, word: key.word, spoken: key.spoken, stretch: stretch) { keyboard.strike(key) }
    }

    private func held(_ modifier: Modifier) -> some View {
        let hold = keyboard.modifiers.hold(modifier)
        let fill = hold == .held ? Look.cyan : hold == .once ? Color.white : Color.white.opacity(0.1)
        return KeyChip(word: modifier.mark, spoken: modifier.spoken,
                       value: hold == .held ? "Held" : hold == .once ? "For the next key" : "",
                       fill: fill, dark: hold != .off, stretch: true) { keyboard.tap(modifier) }
    }
}
