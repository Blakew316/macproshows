import SwiftUI

/// A key on the panel's Mac pages, drawn as a Mac's keyboard prints one: its symbol over its word (a modifier, a
/// media key), its word alone (F5), its symbol alone (an arrow), or a shortcut's name over its keys. As wide as its
/// row lets it be, so a row's keys are all one width and none runs off the panel. Filled, with a dark face, when
/// it's down, as the app's chips are (the seasons' in a show's sheet).
struct KeyCap: View {
    /// A key's height, and the gap between two keys.
    static let height: CGFloat = 44
    static let gap: CGFloat = 8

    var symbol: String? = nil
    var word: String? = nil
    /// A shortcut's keys, under its name ("⌘W").
    var marks: String? = nil
    /// As it's read out, and what's said of how it stands ("Held").
    var spoken: String
    var value = ""
    var fill = Color.white.opacity(0.1)
    var dark = false
    /// Its symbol beside its word, not over it: a key with a row nearly to itself, for a long name.
    var wide = false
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
        if let symbol, let word, wide {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(word)
            }
            .font(.subheadline.weight(.semibold))
        } else if let symbol, let word {
            VStack(spacing: 1) {
                // (Symbols are of different heights: each is given the same, so a row's words stand on one line.)
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(height: 18)
                Text(word).font(.caption).opacity(0.65)
            }
        } else if let word, let marks {
            VStack(spacing: 1) {
                Text(word).font(.subheadline.weight(.semibold))
                Text(marks).font(.caption).opacity(0.65)
            }
        } else if let symbol {
            Image(systemName: symbol).font(.headline)
        } else {
            Text(word ?? "").font(.headline)
        }
    }
}

/// The Mac's own keys, under the panel's field: the pages' tabs, the four modifiers (always there), then the
/// chosen page's three rows (MacKeys.swift says what's on each). Everything is on the modifiers' four columns and
/// every page is as tall as the others, so nothing moves when the page is turned and nothing is ever off the
/// panel's edge. A modifier tapped once goes with the next key only (white); tapped twice quickly it's held on the
/// Mac Pro until it's tapped again, so the trackpad can Command-click (the Mac Pro's blue).
struct MacKeyRows: View {
    @EnvironmentObject var keyboard: KeyboardModel

    var body: some View {
        VStack(spacing: 12) {
            tabs
            VStack(spacing: KeyCap.gap) {
                row { ForEach(Modifier.allCases, id: \.self) { modifier in held(modifier) } }
                switch keyboard.page {
                case .keys:
                    row(MacKeys.editing)
                    HStack(spacing: KeyCap.gap) {
                        VStack(spacing: KeyCap.gap) {
                            ForEach(MacKeys.paging.indices, id: \.self) { row(MacKeys.paging[$0], columns: 2) }
                        }
                        .frame(maxWidth: .infinity)
                        arrows.frame(maxWidth: .infinity)
                    }
                case .shortcuts:
                    let rows = MacKeys.rows(MacKeys.shortcuts, of: 3)
                    ForEach(rows.indices, id: \.self) { at in
                        row {
                            ForEach(rows[at]) { shortcut in
                                KeyCap(word: shortcut.title, marks: shortcut.marks, spoken: shortcut.title) { keyboard.strike(shortcut) }
                            }
                        }
                    }
                case .media:
                    ForEach(MacKeys.media.indices, id: \.self) { row(MacKeys.media[$0]) }
                case .function:
                    let rows = MacKeys.rows(MacKeys.function, of: MacKeys.across)
                    ForEach(rows.indices, id: \.self) { row(rows[$0]) }
                }
            }
        }
        // (A key's words are sized for its key: they don't grow past it with the phone's text size.)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.impact(weight: .light), trigger: keyboard.struck)
        .sensoryFeedback(.selection, trigger: keyboard.page)
    }

    /// The pages' names on one strip, the chosen one on a white capsule (as the app's chips show what's chosen).
    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(KeyPage.allCases) { page in
                let chosen = keyboard.page == page
                Button { withAnimation(.snappy) { keyboard.page = page } } label: {
                    Text(page.title).font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .foregroundStyle(chosen ? Color.black : Color.white.opacity(0.75))
                        .background { if chosen { Capsule().fill(.white) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScale(scale: 0.95))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    /// The arrows as a keyboard has them: Up over Left, Down and Right.
    private var arrows: some View {
        let keys = MacKeys.arrows
        return VStack(spacing: KeyCap.gap) {
            row {
                Color.clear.frame(maxWidth: .infinity)
                cap(keys[1])
                Color.clear.frame(maxWidth: .infinity)
            }
            row {
                cap(keys[0])
                cap(keys[2])
                cap(keys[3])
            }
        }
    }

    /// One row of the panel: its keys share its width equally.
    private func row<Keys: View>(@ViewBuilder _ keys: () -> Keys) -> some View {
        HStack(spacing: KeyCap.gap) { keys() }.frame(height: KeyCap.height)
    }

    /// A row of [keys], sharing [columns] of the panel's four (the four that page share two, beside the arrows).
    /// A key two columns wide has its symbol beside its whole name (MacKeys.beside).
    private func row(_ keys: [MacKey], columns: Int = MacKeys.across) -> some View {
        row { ForEach(keys) { key in cap(key, wide: MacKeys.beside(keys.count, columns: columns)) } }
    }

    private func cap(_ key: MacKey, wide: Bool = false) -> some View {
        KeyCap(symbol: key.symbol, word: key.word, spoken: key.spoken, wide: wide) { keyboard.strike(key) }
    }

    private func held(_ modifier: Modifier) -> some View {
        let hold = keyboard.modifiers.hold(modifier)
        let fill = hold == .held ? Look.cyan : hold == .once ? Color.white : Color.white.opacity(0.1)
        return KeyCap(symbol: modifier.rawValue, word: modifier.word, spoken: modifier.spoken,
                      value: hold == .held ? "Held" : hold == .once ? "For the next key" : "",
                      fill: fill, dark: hold != .off) { keyboard.tap(modifier) }
    }
}
