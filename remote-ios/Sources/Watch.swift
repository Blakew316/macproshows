import SwiftUI

/// Watch, as Woodruff's: the banner (a few titles taking turns, Play and Details over them), Continue Watching,
/// Recently Added, then everything, A–Z. Everything plays on the Mac Pro.
struct WatchView: View {
    @EnvironmentObject var hub: Hub
    var open: (Item) -> Void
    @State private var kind = "movie"
    @State private var page = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if all.isEmpty {
                    empty
                } else {
                    Billboard(titles: featured, page: $page, open: open)
                    if !going.isEmpty { continueRow }
                    row("Recently Added", recent)
                    VStack(alignment: .leading, spacing: 14) {
                        Text(kind == "movie" ? "All Movies" : "All TV Shows").font(.title2.bold()).padding(.horizontal, 20)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                            ForEach(all) { t in
                                Button { open(t) } label: { PosterTile(item: t) }.buttonStyle(PressScale(scale: 0.96))
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.black)
        .overlay(alignment: .top) { switcher }
        .onChange(of: kind) { _, _ in page = 0 }
    }

    // MARK: Parts

    /// Movies | TV Shows, floating in glass over the banner.
    private var switcher: some View {
        HStack(spacing: 0) {
            ForEach([("movie", "Movies"), ("show", "TV Shows")], id: \.0) { k, name in
                Button {
                    withAnimation(.snappy) { kind = k }
                } label: {
                    Text(name).font(.headline)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background { if kind == k { Capsule().fill(.white.opacity(0.28)) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 40)
        .padding(.top, 4)
        .sensoryFeedback(.selection, trigger: kind)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 220)
            if hub.online || hub.libraryLoaded {
                ProgressView().controlSize(.large)
                Text("Loading the library").foregroundStyle(.secondary)
            } else {
                Image(systemName: "desktopcomputer").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("The Mac Pro is off").font(.title3.bold())
                Text("Open Woodruff Watch on it, and its films show here.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40)
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Continue Watching").font(.title2.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(going) { g in
                        Button {
                            hub.send(["op": "playFile", "file": g.file, "titleID": g.titleID, "name": g.label])
                        } label: { WideCard(item: hub.item(g.titleID), title: g.label, pos: g.pos, dur: g.dur) }
                        .buttonStyle(PressScale(scale: 0.96))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func row(_ title: String, _ list: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(list) { t in
                        Button { open(t) } label: { PosterTile(item: t).frame(width: 118) }.buttonStyle(PressScale(scale: 0.96))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: What's shown

    private var all: [Item] {
        (kind == "movie" ? hub.library.movies : hub.library.shows)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var recent: [Item] {
        Array((kind == "movie" ? hub.library.movies : hub.library.shows).sorted { ($0.added ?? "") > ($1.added ?? "") }.prefix(20))
    }

    private var going: [Going] {
        (hub.library.continue ?? []).filter { hub.item($0.titleID)?.kind == kind }
    }

    /// Five with a picture, the same all day (as Woodruff's banner picks them).
    private var featured: [Item] {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let pool = all.filter { $0.backdrop != nil }
        func mix(_ s: String) -> UInt64 {
            var h: UInt64 = 1469598103934665603 &+ UInt64(day)
            for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            return h
        }
        return Array(pool.sorted { mix($0.id) < mix($1.id) }.prefix(5))
    }
}

/// The big picture at the top: one title at a time, every twelve seconds, a swipe turns it.
struct Billboard: View {
    @EnvironmentObject var hub: Hub
    var titles: [Item]
    @Binding var page: Int
    var open: (Item) -> Void

    var body: some View {
        let t = titles.isEmpty ? nil : titles[min(page, titles.count - 1)]
        ZStack(alignment: .bottomLeading) {
            if let t {
                // The picture fills the space without setting its size (a wide one would widen the whole page).
                Color.clear
                    .frame(maxWidth: .infinity).frame(height: 560)
                    .overlay { Picture(t.backdrop ?? t.poster) { Look.mid } }
                    .clipped()
                    .id(t.id)
                    .transition(.opacity)
                    .onTapGesture { open(t) }
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.5), .init(color: .black.opacity(0.75), location: 0.82),
                                   .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            if let t {
                VStack(alignment: .leading, spacing: 10) {
                    Text(t.title).font(.system(size: 38, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.7)
                        .shadow(color: .black.opacity(0.4), radius: 8)
                    if let y = t.year {
                        Text("\(String(y)) · \(t.kind == "movie" ? "Movie" : "TV Show")").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    }
                    if let o = t.overview {
                        Text(o).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                    }
                    HStack(spacing: 12) {
                        PillButton(title: "Play", symbol: "play.fill") { play(t) }
                        PillButton(title: "Details", main: false) { open(t) }
                        Spacer()
                        dots
                    }
                    .padding(.top, 6)
                }
                .id("words-" + t.id)
                .transition(.opacity)
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
            }
        }
        .frame(height: 560)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard titles.count > 1, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            withAnimation(.easeInOut(duration: 0.5)) { page = (page + (v.translation.width < 0 ? 1 : titles.count - 1)) % titles.count }
        })
        .task(id: page) {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled, titles.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.9)) { page = (page + 1) % titles.count }
        }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(titles.indices, id: \.self) { i in
                Circle().fill(.white.opacity(i == page ? 1 : 0.4)).frame(width: 7, height: 7)
            }
        }
    }

    private func play(_ t: Item) {
        if t.kind == "movie", let f = t.file { hub.send(["op": "playFile", "file": f, "titleID": t.id, "name": t.title]) }
        else { open(t) }
    }
}

/// A poster, 2:3, with how far it got.
struct PosterTile: View {
    var item: Item

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                Picture(item.poster) {
                    ZStack {
                        Rectangle().fill(Color(white: 0.13))
                        Text(item.title).font(.caption.bold()).multilineTextAlignment(.center).padding(8).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let p = item.pos, let d = item.dur, d > 0 { Bar(value: p / d).padding(8) }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.06)))
    }
}

/// A wide picture with a progress bar, its name and the time left under it (Continue Watching).
struct WideCard: View {
    var item: Item?
    var title: String
    var pos: Double
    var dur: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picture(item?.backdrop ?? item?.poster) { Rectangle().fill(Color(white: 0.13)) }
                .frame(width: 290, height: 163)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottom) { Bar(value: pos / max(1, dur)).padding(.horizontal, 14).padding(.bottom, 12) }
                .clipShape(.rect(cornerRadius: 16))
            Text(title).font(.headline).lineLimit(1).frame(width: 290, alignment: .leading)
            Text(remaining(pos, dur)).font(.subheadline).foregroundStyle(.secondary)
        }
        .foregroundStyle(.white)
    }
}

struct Bar: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(.white).frame(width: g.size.width * min(1, max(0.02, value)))
            }
        }
        .frame(height: 5)
    }
}

// MARK: Search

struct SearchView: View {
    @EnvironmentObject var hub: Hub
    var open: (Item) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("Search the Library", systemImage: "magnifyingglass",
                                           description: Text("Find a film or show in Movies and TV Shows."))
                } else if found.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                            ForEach(found) { t in
                                Button { open(t) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        PosterTile(item: t)
                                        Text(t.title).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(PressScale(scale: 0.96))
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .background(Color.black)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movies and TV Shows")
        }
    }

    private var found: [Item] {
        let words = query.split(separator: " ").map(String.init)
        return (hub.library.movies + hub.library.shows)
            .filter { t in words.allSatisfy { t.title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

// MARK: A title

/// A title's page: its picture, story, Play on the Mac Pro; a show's seasons and episodes.
struct TitleSheet: View {
    @EnvironmentObject var hub: Hub
    @Environment(\.dismiss) private var dismiss
    let item: Item
    var played: () -> Void
    @State private var episodes: [EpisodeItem]?
    @State private var season = 1
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(maxWidth: .infinity).frame(height: 300)
                    .overlay { Picture(item.backdrop ?? item.poster) { Look.mid } }
                    .clipped()
                    .overlay { LinearGradient(colors: [.clear, .clear, Color(white: 0.07)], startPoint: .top, endPoint: .bottom) }
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.title).font(.system(size: 32, weight: .heavy))
                    Text([item.year.map(String.init), item.kind == "movie" ? "Movie" : "TV Show"].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    if item.kind == "movie" { movieButtons }
                    if let o = item.overview { Text(o).font(.body).foregroundStyle(.white.opacity(0.85)) }
                    if item.kind == "show" { showList }
                }
                .padding(.horizontal, 20)
                .offset(y: -30)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Color(white: 0.07))
        .presentationDragIndicator(.visible)
        .onAppear { if item.kind == "show" { load() } }
    }

    private var movieButtons: some View {
        VStack(spacing: 10) {
            if let f = item.file {
                wide(item.pos != nil ? "Resume · \(remaining(item.pos, item.dur))" : "Play on Mac Pro", main: true) {
                    play(["op": "playFile", "file": f, "titleID": item.id, "name": item.title])
                }
                if item.pos != nil {
                    wide("Start Over", main: false) { play(["op": "playFile", "file": f, "titleID": item.id, "name": item.title, "from": 0]) }
                }
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var showList: some View {
        if let eps = episodes {
            let seasons = Array(Set(eps.map(\.season))).sorted()
            if let next = eps.last(where: { $0.pos != nil }) ?? eps.first {
                wide(next.pos != nil ? "Resume \(code(next))" : "Play \(code(next))", main: true) {
                    play(["op": "playFile", "file": next.file, "titleID": item.id, "name": next.name])
                }
                .padding(.vertical, 6)
            }
            if seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(seasons, id: \.self) { s in
                            Button { withAnimation(.snappy) { season = s } } label: {
                                Text(s == 0 ? "Specials" : "Season \(s)").font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16).frame(height: 36)
                                    .foregroundStyle(season == s ? .black : .white)
                                    .background(Capsule().fill(season == s ? Color.white : Color.white.opacity(0.1)))
                            }
                            .buttonStyle(PressScale(scale: 0.95))
                        }
                    }
                }
                .sensoryFeedback(.selection, trigger: season)
            }
            VStack(spacing: 8) {
                ForEach(eps.filter { $0.season == season }) { e in
                    Button { play(["op": "playFile", "file": e.file, "titleID": item.id, "name": e.name]) } label: {
                        HStack(spacing: 14) {
                            Text(e.number.map(String.init) ?? "·").font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(.secondary).frame(width: 30)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(e.label).font(.body.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(2)
                                if let p = e.pos, let d = e.dur, d > 0 { Bar(value: p / d) }
                                else if let d = e.dur { Text("\(Int(d / 60)) min").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Image(systemName: "play.fill").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))
                    }
                    .buttonStyle(PressScale(scale: 0.98))
                    .foregroundStyle(.white)
                }
            }
            .padding(.top, 6)
        } else if failed {
            Text("The Mac Pro didn't answer. Make sure Woodruff Watch is open on it.").foregroundStyle(.secondary)
            PillButton(title: "Try Again", main: false) { failed = false; load() }
        } else {
            HStack(spacing: 10) { ProgressView(); Text("Getting the episodes").foregroundStyle(.secondary) }.padding(.top, 10)
        }
    }

    private func code(_ e: EpisodeItem) -> String { "S\(e.season) E\(e.number ?? 1)" }

    private func play(_ c: [String: Any]) {
        hub.send(c)
        dismiss()
        played()
    }

    private func load() {
        hub.episodes(item) { list in
            guard let list else { failed = true; return }
            episodes = list
            season = list.last(where: { $0.pos != nil })?.season ?? list.first?.season ?? 1
        }
    }

    private func wide(_ t: String, main: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Label(t, systemImage: main ? "play.fill" : "arrow.counterclockwise")
                .font(.headline)
                .frame(maxWidth: .infinity).frame(height: 52)
                .foregroundStyle(main ? .black : .white)
                .background(Capsule().fill(main ? Color.white : Color.white.opacity(0.12)))
        }
        .buttonStyle(PressScale(scale: 0.97))
    }
}
