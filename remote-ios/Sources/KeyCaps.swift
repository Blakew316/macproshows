import SwiftUI

/// A key drawn as a Mac's keyboard prints one: its symbol over its word (a modifier, Escape), its word alone (F5),
/// or its symbol alone (an arrow). As wide as its row lets it be, so a row's keys are all one width and none runs
/// off its edge. Filled, with a dark face, when it's down, as the app's chips are (the seasons' in a show's sheet).
struct KeyCap: View {
    /// A key's height, and the gap between two keys.
    static let height: CGFloat = 44
    static let gap: CGFloat = 8

    var symbol: String? = nil
    var word: String? = nil
    /// As it's read out, and what's said of how it stands ("Held").
    var spoken: String
    var value = ""
    var fill = Color.white.opacity(0.1)
    var dark = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            face
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: KeyCap.height)
                .foregroundStyle(dark ? Color.black : Color.white)
                .background(RoundedRectangle(cornerRadius: 14).fill(fill))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(PressScale(scale: 0.95))
        .accessibilityLabel(spoken)
        .accessibilityValue(value)
    }

    @ViewBuilder private var face: some View {
        if let symbol, let word {
            VStack(spacing: 1) {
                // (Symbols are of different heights: each is given the same, so a row's words stand on one line.)
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(height: 18)
                Text(word).font(.caption).opacity(0.65)
            }
        } else if let symbol {
            Image(systemName: symbol).font(.headline)
        } else {
            Text(word ?? "").font(.headline)
        }
    }
}

/// A row of keys sharing its width equally, each struck with the modifiers that are down: Tab and the arrows on
/// the keyboard panel.
struct KeyRow: View {
    @EnvironmentObject var keyboard: KeyboardModel
    var keys: [MacKey]

    var body: some View {
        HStack(spacing: KeyCap.gap) {
            ForEach(keys) { key in
                KeyCap(symbol: key.symbol, word: key.word, spoken: key.spoken) { keyboard.strike(key) }
            }
        }
        .frame(height: KeyCap.height)
        // (A key's word is sized for its key: it doesn't grow past it with the phone's text size.)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Escape and the four modifier keys in one row: in the trackpad's bottom edge, and under the keyboard panel's
/// field. A modifier tapped once goes with the next key or the next click only (white); tapped twice quickly it's
/// held on the Mac Pro until it's tapped again (the Mac Pro's blue).
struct ModifierRow: View {
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        HStack(spacing: KeyCap.gap) {
            KeyCap(symbol: MacKeys.escape.symbol, word: MacKeys.escape.word, spoken: MacKeys.escape.spoken) {
                keyboard.strike(MacKeys.escape)
            }
            ForEach(Modifier.allCases, id: \.self) { modifier in held(modifier) }
        }
        .frame(height: KeyCap.height)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func held(_ modifier: Modifier) -> some View {
        let hold = keyboard.modifiers.hold(modifier)
        let fill = hold == .held ? Look.cyan : hold == .once ? Color.white : Color.white.opacity(0.1)
        return KeyCap(symbol: modifier.rawValue, word: modifier.word, spoken: modifier.spoken,
                      value: hold == .held ? "Held" : hold == .once ? "For the next key or click" : "",
                      fill: fill, dark: hold != .off) { keyboard.tap(modifier) }
    }
}
