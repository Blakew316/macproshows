import SwiftUI

@main
struct WoodruffRemoteApp: App {
    @StateObject private var hub = Hub()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(hub)
                .onChange(of: phase) { _, now in
                    if now == .active { hub.start() } else { hub.stop() }
                }
                .onAppear { hub.start() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var hub: Hub

    var body: some View {
        TabView {
            Tab("Remote", systemImage: "playpause") { RemoteView() }
            Tab("Library", systemImage: "film.stack") { LibraryView() }
            Tab("Trackpad", systemImage: "rectangle.and.hand.point.up.left") { TrackpadView() }
        }
        .tint(Look.cyan)
    }
}

/// Whether the Mac Pro is there, at the top of each screen.
struct Status: View {
    @EnvironmentObject var hub: Hub

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(hub.online ? Color.green : Color.orange).frame(width: 8, height: 8)
            Text(words).font(.footnote).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var words: String {
        if !hub.configured { return "This build has no remote key" }
        if !hub.reached { return "Can't reach the Mac Studio" }
        return hub.online ? "Mac Pro connected" : "Open Woodruff Watch on the Mac Pro"
    }
}

// MARK: Remote

struct RemoteView: View {
    @EnvironmentObject var hub: Hub
    @State private var scrub: Double?

    var body: some View {
        ZStack {
            Look.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 28) {
                    Status()
                    nowPlaying
                    transport
                    volume
                    pad
                }
                .padding(20)
            }
        }
    }

    private var s: MacState { hub.state }

    private var nowPlaying: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(s.playing ? (s.title ?? "Playing") : "Nothing playing")
                .font(.title2.bold())
                .lineLimit(2)
            if s.playing, let dur = s.dur, dur > 0 {
                Slider(value: Binding(get: { scrub ?? s.pos ?? 0 }, set: { scrub = $0 }), in: 0...dur) { editing in
                    if !editing, let to = scrub { hub.send(["op": "seekTo", "pos": to]); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { scrub = nil } }
                }
                HStack {
                    Text(clock(scrub ?? s.pos))
                    Spacer()
                    Text("-" + clock(dur - (scrub ?? s.pos ?? 0)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transport: some View {
        HStack(spacing: 36) {
            round("gobackward.10", size: 26) { hub.send(["op": "seek", "by": -10]) }
            Button { hub.send(["op": "toggle"]) } label: {
                Image(systemName: (s.paused ?? true) || !s.playing ? "play.fill" : "pause.fill")
                    .font(.system(size: 34))
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(.white))
                    .foregroundStyle(Look.deep)
            }
            round("goforward.30", size: 26) { hub.send(["op": "seek", "by": 30]) }
        }
        .disabled(!s.playing)
        .opacity(s.playing ? 1 : 0.4)
    }

    private var volume: some View {
        VStack(spacing: 12) {
            HStack(spacing: 24) {
                round("speaker.minus.fill", size: 20) { hub.send(["op": "volume", "by": -6]) }
                Button { hub.send(["op": "mute"]) } label: {
                    Text((s.muted ?? false) ? "Muted" : "\(s.volume ?? 0)")
                        .font(.headline.monospacedDigit())
                        .frame(width: 84, height: 44)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                round("speaker.plus.fill", size: 20) { hub.send(["op": "volume", "by": 6]) }
            }
            HStack(spacing: 12) {
                pill("Full Screen") { hub.send(["op": "fullscreen"]) }
                pill("Close Film") { hub.send(["op": "close"]) }
            }
            .disabled(!s.playing)
            .opacity(s.playing ? 1 : 0.4)
        }
        .foregroundStyle(.white)
    }

    /// Arrows, OK and Back, as the Mac Pro's keys.
    private var pad: some View {
        VStack(spacing: 10) {
            key("chevron.up", "up")
            HStack(spacing: 10) {
                key("chevron.left", "left")
                Button { hub.send(["op": "key", "key": "return"]) } label: {
                    Text("OK").font(.headline).frame(width: 70, height: 70).background(Circle().fill(.white.opacity(0.18)))
                }
                key("chevron.right", "right")
            }
            key("chevron.down", "down")
            HStack(spacing: 12) {
                pill("Back") { hub.send(["op": "key", "key": "escape"]) }
                pill("Space") { hub.send(["op": "key", "key": "space"]) }
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
    }

    private func round(_ icon: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).frame(width: 56, height: 56).background(Circle().fill(.white.opacity(0.12)))
        }
        .foregroundStyle(.white)
    }

    private func key(_ icon: String, _ name: String) -> some View {
        Button { hub.send(["op": "key", "key": name]) } label: {
            Image(systemName: icon).font(.title3.bold()).frame(width: 64, height: 64).background(Circle().fill(.white.opacity(0.12)))
        }
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(height: 40)
                .background(Capsule().fill(.white.opacity(0.12)))
        }
        .foregroundStyle(.white)
    }
}

// MARK: Library

struct LibraryView: View {
    @EnvironmentObject var hub: Hub
    @State private var kind = "movie"
    @State private var query = ""
    @State private var picked: Item?

    var body: some View {
        NavigationStack {
            ZStack {
                Look.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Status()
                        Picker("", selection: $kind) {
                            Text("Movies").tag("movie")
                            Text("TV Shows").tag("show")
                        }
                        .pickerStyle(.segmented)
                        if query.isEmpty, !going.isEmpty {
                            Text("Continue Watching").font(.headline)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(going) { g in
                                        Button { hub.send(["op": "playFile", "file": g.file, "titleID": g.titleID, "name": g.label]) } label: {
                                            Poster(item: item(g.titleID), caption: g.label, progress: g.pos / max(1, g.dur))
                                        }
                                    }
                                }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
                            ForEach(list) { t in
                                Button { picked = t } label: { Poster(item: t, caption: t.title, progress: progress(t)) }
                            }
                        }
                    }
                    .padding(20)
                }
                .refreshable { hub.loadLibrary() }
            }
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Search movies and shows")
            .sheet(item: $picked) { t in TitleSheet(item: t).environmentObject(hub) }
        }
    }

    private var list: [Item] {
        let all = kind == "movie" ? hub.library.movies : hub.library.shows
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        let words = q.split(separator: " ").map(String.init)
        return (hub.library.movies + hub.library.shows)
            .filter { t in words.allSatisfy { t.title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var going: [Going] {
        (hub.library.continue ?? []).filter { g in item(g.titleID)?.kind == kind }
    }

    private func item(_ id: String) -> Item? {
        hub.library.movies.first { $0.id == id } ?? hub.library.shows.first { $0.id == id }
    }

    private func progress(_ t: Item) -> Double? {
        guard let p = t.pos, let d = t.dur, d > 0 else { return nil }
        return p / d
    }
}

struct Poster: View {
    var item: Item?
    var caption: String
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08))
                if let p = item?.poster, let url = URL(string: p) {
                    AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                } else {
                    Text(caption).font(.caption.bold()).multilineTextAlignment(.center).padding(6).frame(maxHeight: .infinity)
                }
                if let progress {
                    GeometryReader { g in
                        Capsule().fill(Look.cyan).frame(width: g.size.width * min(1, progress), height: 4)
                    }
                    .frame(height: 4)
                    .padding(8)
                }
            }
            .frame(width: 104, height: 156)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(caption).font(.caption).lineLimit(1).frame(width: 104, alignment: .leading)
        }
        .foregroundStyle(.white)
    }
}

/// A title: Play on the Mac Pro; for a show, its episodes.
struct TitleSheet: View {
    @EnvironmentObject var hub: Hub
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var episodes: [EpisodeItem]?
    @State private var season = 1
    @State private var failed = false

    var body: some View {
        ZStack {
            Look.deep.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let b = item.backdrop, let url = URL(string: b) {
                        AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                            .frame(height: 200).clipped()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(item.title).font(.title.bold())
                        Text([item.year.map(String.init), item.kind == "movie" ? "Movie" : "TV Show"].compactMap { $0 }.joined(separator: "  ·  "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let o = item.overview { Text(o).font(.callout) }
                        if item.kind == "movie" { movieButtons } else { showList }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 30)
            }
        }
        .presentationDetents([.large])
        .onAppear { if item.kind == "show" { load() } }
    }

    private var movieButtons: some View {
        HStack(spacing: 12) {
            if let f = item.file {
                big(item.pos != nil ? "Resume on Mac Pro" : "Play on Mac Pro") {
                    hub.send(["op": "playFile", "file": f, "titleID": item.id, "name": item.title]); dismiss()
                }
                if item.pos != nil {
                    small("Start Over") { hub.send(["op": "playFile", "file": f, "titleID": item.id, "name": item.title, "from": 0]); dismiss() }
                }
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var showList: some View {
        if let eps = episodes {
            let seasons = Array(Set(eps.map(\.season))).sorted()
            if seasons.count > 1 {
                Picker("Season", selection: $season) {
                    ForEach(seasons, id: \.self) { s in Text(s == 0 ? "Specials" : "Season \(s)").tag(s) }
                }
                .pickerStyle(.segmented)
            }
            ForEach(eps.filter { $0.season == season }) { e in
                Button { hub.send(["op": "playFile", "file": e.file, "titleID": item.id, "name": e.name]); dismiss() } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(e.label).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                        if let p = e.pos, let d = e.dur, d > 0 {
                            ProgressView(value: min(1, p / d)).tint(Look.cyan)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
                }
                .foregroundStyle(.white)
            }
        } else if failed {
            Text("The Mac Pro didn't answer. Make sure Woodruff Watch is open on it.").foregroundStyle(.secondary)
            small("Try Again") { failed = false; load() }
        } else {
            ProgressView("Asking the Mac Pro for the episodes…").padding(.top, 10)
        }
    }

    private func load() {
        hub.episodes(item) { list in
            guard let list else { failed = true; return }
            episodes = list
            let watched = list.filter { $0.pos != nil }
            season = watched.last?.season ?? list.first?.season ?? 1
        }
    }

    private func big(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.headline).padding(.horizontal, 22).frame(height: 46).background(Capsule().fill(.white)).foregroundStyle(Look.deep)
        }
    }

    private func small(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.headline).padding(.horizontal, 20).frame(height: 46).background(Capsule().fill(.white.opacity(0.15))).foregroundStyle(.white)
        }
    }
}
