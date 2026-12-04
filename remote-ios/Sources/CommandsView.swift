import SwiftUI

/// The Commands page: what a Mac's menus and keyboard do that a trackpad can't, as a list with each one's shortcut
/// beside it, the way a menu writes them. A tap carries one out on the Mac Pro, with any modifier that's down. The
/// field at the top finds one by its name. Further down are the keys an iPhone's keyboard hasn't and F1 to F12,
/// drawn as a keyboard's. While Woodruff Watch shows a film, the film's own head the list. What's on the list is
/// MacCommands.swift's to say: nothing is added here.
struct CommandsView: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel
    // (`-find vol` opens with that searched for, and `-at Media` scrolled to that part: for pictures from the
    // simulator, remote-ios/shots.sh.)
    @State private var query = UserDefaults.standard.string(forKey: "find") ?? ""
    @FocusState private var searching: Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Text("Commands").font(.system(size: 32, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer(minLength: 0)
                            StatusChip()
                        }
                        CapsuleField(text: $query, prompt: "Search commands", symbol: "magnifyingglass", submit: .search,
                                     focused: $searching) { searching = false }
                    }
                    if found.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 30) }
                    ForEach(found) { group in part(group).id(group.title) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.immediately)
            .onAppear {
                guard let at = UserDefaults.standard.string(forKey: "at") else { return }
                // (Once the page is laid out: before that there's nowhere to scroll to.)
                DispatchQueue.main.async { reader.scrollTo(at, anchor: .top) }
            }
        }
        .background(Color.black)
        .overlay(alignment: .top) { TopStrip() }
    }

    /// What the search finds of the list: all of it, when nothing's searched for.
    private var found: [CommandGroup] {
        let film = hub.state.playing ? [MacCommands.playing(paused: hub.state.paused == true)] : []
        return MacCommands.matching(query, in: film + MacCommands.groups)
    }

    /// A part of the list under its heading: lines of commands, or keys.
    @ViewBuilder private func part(_ group: CommandGroup) -> some View {
        if group.keys.isEmpty {
            ListSection(title: group.title) {
                ForEach(group.rows) { command in
                    Button { keyboard.run(command) } label: { line(command) }
                        .buttonStyle(RowPress())
                        .accessibilityLabel(command.title)
                    if command != group.rows.last { ListRule(inset: 52) }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ListHeading(title: group.title)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: KeyCap.gap), count: MacKeys.columns),
                          spacing: KeyCap.gap) {
                    ForEach(group.keys) { key in
                        KeyCap(symbol: key.symbol, word: key.word, spoken: key.spoken) { keyboard.strike(key) }
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
        }
    }

    /// One command: its picture, its name, and its shortcut at the right as a Mac's menus write it.
    private func line(_ command: MacCommand) -> some View {
        HStack(spacing: 12) {
            Image(systemName: command.symbol).font(.body).foregroundStyle(Look.ice).frame(width: 26)
            Text(command.title).font(.body).foregroundStyle(.white)
            Spacer(minLength: 8)
            Text(command.marks).font(.body).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
