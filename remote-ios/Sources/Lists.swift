import SwiftUI

// What the Commands and Settings pages' lists are made of: a heading, the ground a group of lines stands on, the
// rule between two lines, and how a line answers a finger. Both pages draw with these, so they read as one.

/// The heading over a part of a page: small, grey, in capitals.
struct ListHeading: View {
    var title: String

    var body: some View {
        Text(title.uppercased()).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 14)
    }
}

/// A part of a page under its heading: its lines, one under the other, on one rounded ground (the fill and the
/// corners the Mac Pro's sheet gives each of its own lines).
struct ListSection<Lines: View>: View {
    var title: String
    @ViewBuilder var lines: () -> Lines

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ListHeading(title: title)
            VStack(spacing: 0) { lines() }
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// The rule between two lines of a section, set in from the left by [inset] (past a line's picture, where it has
/// one).
struct ListRule: View {
    var inset: CGFloat = 14

    var body: some View {
        Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.leading, inset)
    }
}

/// A line that does something lights under the finger, as a menu's does.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
