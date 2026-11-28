import Foundation

/// One film or show in the library.
struct Title: Codable {
    var id: String          // its Drive file (a loose film) or folder
    var kind: String        // "movie" or "show"
    var name: String        // as named in Drive
    var title: String
    var year: Int?
    var file: String?       // a film's video
    var added: String       // createdTime, for "Recently added"
    var thumb: String?      // Drive's own picture of the video, when there's nothing better
    var poster: String?     // TMDB
    var backdrop: String?
    var overview: String?
    var looked: Bool?       // TMDB has been asked
    var width: Int?         // a film's picture, from Drive
    var height: Int?
    var durationMs: Double?

    init(id: String, kind: String, name: String, title: String, year: Int?, file: String?, added: String, thumb: String?,
         poster: String?, backdrop: String?, overview: String?, looked: Bool?, width: Int? = nil, height: Int? = nil,
         durationMs: Double? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.title = title; self.year = year; self.file = file
        self.added = added; self.thumb = thumb; self.poster = poster; self.backdrop = backdrop; self.overview = overview
        self.looked = looked; self.width = width; self.height = height; self.durationMs = durationMs
    }
}

/// An episode of a show.
struct Episode {
    var file: Drive.File
    var season: Int
    var number: Int?
    var label: String
}

/// The family's Movies and TV Shows folders in Google Drive, kept on this Mac so the window opens with them at once.
final class Library {
    static let shared = Library()

    private(set) var movies: [Title] = []
    private(set) var shows: [Title] = []
    private(set) var updated: Date?
    var onChange: (() -> Void)?

    private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shows", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }()

    private struct Saved: Codable { var movies: [Title]; var shows: [Title]; var updated: Date? }

    init() {
        if Check.on {
            func t(_ id: String, _ kind: String, _ name: String, _ year: Int, _ added: String) -> Title {
                return Title(id: id, kind: kind, name: name, title: name, year: year, file: kind == "movie" ? id : nil, added: added,
                             thumb: nil, poster: nil, backdrop: nil,
                             overview: "A sample title for checking how the window looks, with a story long enough to wrap onto a second line or a third.", looked: true)
            }
            movies = ["The Matrix", "Inception", "Interstellar", "Dune", "Heat", "Alien", "Arrival", "Gladiator", "Jaws", "Up", "Coco", "Her"]
                .enumerated().map { t("m\($0.offset)", "movie", $0.element, 1990 + $0.offset, "2026-0\($0.offset % 9 + 1)-01") }
            shows = ["Breaking Bad", "The Office", "Severance", "Succession", "Dark", "Lost", "Fargo", "Chernobyl"]
                .enumerated().map { t("s\($0.offset)", "show", $0.element, 2005 + $0.offset, "2026-0\($0.offset % 9 + 1)-01") }
            updated = Date()
            return
        }
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            movies = s.movies; shows = s.shows; updated = s.updated
        }
    }

    /// Each video's size and length, by its Drive file (films from the library, episodes as their show is opened).
    private var episodeVideos: [String: (big: Bool, durationMs: Double?)] = [:]
    func video(_ file: String) -> (big: Bool, durationMs: Double?) {
        if let e = episodeVideos[file] { return e }
        if let t = movies.first(where: { $0.file == file }) { return ((t.width ?? 0) > 1920 || (t.height ?? 0) > 1088, t.durationMs) }
        return (false, nil)
    }

    func title(_ id: String) -> Title? {
        return movies.first { $0.id == id } ?? shows.first { $0.id == id }
    }

    private func store() {
        if let d = try? JSONEncoder().encode(Saved(movies: movies, shows: shows, updated: updated)) { try? d.write(to: file) }
    }

    private(set) var busy = false

    /// Reads both folders again; [done] with nil, or why it couldn't.
    func refresh(_ done: @escaping (String?) -> Void) {
        guard !busy, !Check.on else { done(nil); return }
        busy = true
        Drive.findFolder(["Movies", "Movie", "Films"]) { moviesID in
            Drive.findFolder(["TV Shows", "TV shows", "TV", "Shows", "Series"]) { showsID in
                guard moviesID != nil || showsID != nil else {
                    self.busy = false
                    done("No “Movies” or “TV Shows” folder in this Google Drive. Sign in with the account the TVs use.")
                    return
                }
                self.readMovies(moviesID) { movies, e1 in
                    self.readShows(showsID) { shows, e2 in
                        self.busy = false
                        if let e = e1 ?? e2 { done(e); return }
                        let old = Dictionary((self.movies + self.shows).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                        func keep(_ t: Title) -> Title {
                            guard let o = old[t.id], o.name == t.name else { return t }
                            var n = t
                            n.poster = o.poster; n.backdrop = o.backdrop; n.overview = o.overview; n.looked = o.looked
                            n.year = t.year ?? o.year
                            return n
                        }
                        self.movies = movies.map(keep).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                        self.shows = shows.map(keep).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                        self.updated = Date()
                        self.store()
                        self.onChange?()
                        done(nil)
                        self.fillFromTMDB()
                    }
                }
            }
        }
    }

    /// Each loose video a film; each folder a film (its biggest video).
    private func readMovies(_ folder: String?, _ done: @escaping ([Title], String?) -> Void) {
        guard let folder = folder else { done([], nil); return }
        Drive.children(folder) { r in
            guard case .success(let list) = r else { done([], "Couldn't read the Movies folder."); return }
            var out: [Title] = []
            for f in list where f.isVideo {
                let n = Names.parse(f.name, stripExtension: true)
                out.append(Title(id: f.id, kind: "movie", name: f.name, title: n.title, year: n.year, file: f.id,
                                 added: f.created, thumb: f.thumbnail, poster: nil, backdrop: nil, overview: nil, looked: nil,
                                 width: f.width, height: f.height, durationMs: f.durationMs))
            }
            let folders = list.filter { $0.isFolder }
            var left = folders.count
            guard left > 0 else { done(out, nil); return }
            for f in folders {
                Drive.children(f.id) { r in
                    if case .success(let inside) = r, let v = inside.filter({ $0.isVideo }).max(by: { $0.size < $1.size }) {
                        let n = Names.parse(f.name, stripExtension: false)
                        out.append(Title(id: f.id, kind: "movie", name: f.name, title: n.title, year: n.year, file: v.id,
                                         added: f.created, thumb: v.thumbnail, poster: nil, backdrop: nil, overview: nil, looked: nil,
                                         width: v.width, height: v.height, durationMs: v.durationMs))
                    }
                    left -= 1
                    if left == 0 { done(out, nil) }
                }
            }
        }
    }

    private func readShows(_ folder: String?, _ done: @escaping ([Title], String?) -> Void) {
        guard let folder = folder else { done([], nil); return }
        Drive.children(folder) { r in
            guard case .success(let list) = r else { done([], "Couldn't read the TV Shows folder."); return }
            let out = list.filter { $0.isFolder }.map { f -> Title in
                let n = Names.parse(f.name, stripExtension: false)
                return Title(id: f.id, kind: "show", name: f.name, title: n.title, year: n.year, file: nil,
                             added: f.created, thumb: nil, poster: nil, backdrop: nil, overview: nil, looked: nil)
            }
            done(out, nil)
        }
    }

    /// A show's episodes: its season folders' videos (or its own, as season 1), in order.
    func episodes(of show: Title, _ done: @escaping ([Episode]) -> Void) {
        if Check.on {
            let eps = (1...2).flatMap { s in (1...6).map { (e: Int) -> Episode in
                Episode(file: Drive.File(id: "\(show.id)-\(s)-\(e)", name: "S\(s)E\(e)", mimeType: "video/mp4", size: 0, created: "",
                                         thumbnail: nil, durationMs: 2_820_000, width: 1920, height: 1080),
                        season: s, number: e, label: "\(e). Episode \(e)") } }
            DispatchQueue.main.async { done(eps) }
            return
        }
        Drive.children(show.id) { r in
            guard case .success(let top) = r else { done([]); return }
            var out: [Episode] = top.filter { $0.isVideo }.map { Self.episode($0, season: nil) }
            let seasons = top.filter { $0.isFolder }
            var left = seasons.count
            func finish() {
                for e in out { self.episodeVideos[e.file.id] = (e.file.tooBig, e.file.durationMs) }
                done(out.sorted { ($0.season, $0.number ?? 999, $0.file.name) < ($1.season, $1.number ?? 999, $1.file.name) })
            }
            guard left > 0 else { finish(); return }
            for s in seasons {
                let number = Names.seasonNumber(s.name)
                Drive.children(s.id) { r in
                    if case .success(let inside) = r { out += inside.filter { $0.isVideo }.map { Self.episode($0, season: number) } }
                    left -= 1
                    if left == 0 { finish() }
                }
            }
        }
    }

    private static func episode(_ f: Drive.File, season: Int?) -> Episode {
        let code = Names.episodeCode(f.name)
        let s = code?.season ?? season ?? 1
        // The episode's own name, after its code ("Show.S01E02.Cat's.in.the.Bag.1080p.mkv" → "Cat's in the Bag").
        var name = (f.name as NSString).deletingPathExtension
        if let r = name.range(of: "[Ss]\\d{1,2}[ ._-]?[Ee]\\d{1,3}", options: .regularExpression) {
            name = String(name[r.upperBound...])
        }
        name = name.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
        if let r = name.range(of: "\\b(2160p|1080p|720p|480p|4k|bluray|web-?dl|webrip|hdtv|x264|x265|hevc|h264|h265|hdr|10bit)\\b.*",
                              options: [.regularExpression, .caseInsensitive]) {
            name = String(name[..<r.lowerBound])
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        let number = code?.episode
        let label: String
        if let n = number { label = name.isEmpty ? "Episode \(n)" : "\(n). \(name)" } else {
            label = Names.parse(f.name, stripExtension: true).title
        }
        return Episode(file: f, season: s, number: number, label: label)
    }

    // MARK: Posters

    /// Posters and stories from TMDB, four at a time, for titles not yet looked up (when there's a TMDB key). The
    /// page is drawn again once, when they're all in (drawn again every few, the old Mac spent its time redrawing
    /// hundreds of posters, and the banner changed each time).
    private func fillFromTMDB() {
        guard TMDB.key != nil, !filling else { return }
        let todo = (movies + shows).filter { $0.looked != true }.map { $0.id }
        guard !todo.isEmpty else { return }
        filling = true
        var i = 0, running = 0
        func next() {
            while running < 4 && i < todo.count {
                let id = todo[i]; i += 1
                guard let t = title(id) else { continue }
                running += 1
                TMDB.lookUp(t) { found in
                    self.update(id) { e in
                        e.looked = true
                        if let f = found { e.poster = f.poster; e.backdrop = f.backdrop; e.overview = f.overview; e.year = e.year ?? f.year }
                    }
                    running -= 1
                    if i >= todo.count && running == 0 {
                        self.filling = false
                        self.store()
                        self.onChange?()
                    } else {
                        next()
                    }
                }
            }
        }
        next()
    }
    private var filling = false

    private func update(_ id: String, _ change: (inout Title) -> Void) {
        if let i = movies.firstIndex(where: { $0.id == id }) { change(&movies[i]) }
        if let i = shows.firstIndex(where: { $0.id == id }) { change(&shows[i]) }
    }
}

/// Reading a title and year out of a file or folder name ("The.Matrix.1999.1080p.BluRay.mkv" → "The Matrix", 1999).
enum Names {
    static func parse(_ raw: String, stripExtension: Bool) -> (title: String, year: Int?) {
        var s = stripExtension ? (raw as NSString).deletingPathExtension : raw
        s = s.replacingOccurrences(of: "[._]", with: " ", options: .regularExpression)
        var year: Int?
        if let r = s.range(of: "[\\(\\[]?(19|20)\\d{2}[\\)\\]]?", options: .regularExpression) {
            let digits = s[r].filter { $0.isNumber }
            year = Int(digits)
            if r.lowerBound > s.startIndex { s = String(s[..<r.lowerBound]) }
        }
        if let r = s.range(of: "\\b(2160p|1080p|720p|480p|4k|uhd|bluray|blu-ray|brrip|bdrip|web-?dl|webrip|hdtv|dvdrip|remux|x264|x265|hevc|h264|h265|hdr|10bit)\\b",
                           options: [.regularExpression, .caseInsensitive]), r.lowerBound > s.startIndex {
            s = String(s[..<r.lowerBound])
        }
        if let r = s.range(of: "\\bS\\d{1,2}E\\d{1,3}\\b.*", options: [.regularExpression, .caseInsensitive]), r.lowerBound > s.startIndex {
            s = String(s[..<r.lowerBound])
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return (s.isEmpty ? raw : s, year)
    }

    static func seasonNumber(_ name: String) -> Int {
        if let r = name.range(of: "\\d+", options: .regularExpression) { return Int(name[r]) ?? 1 }
        return name.lowercased().contains("special") ? 0 : 1
    }

    static func episodeCode(_ name: String) -> (season: Int, episode: Int)? {
        guard let r = name.range(of: "[Ss](\\d{1,2})[ ._-]?[Ee](\\d{1,3})", options: .regularExpression) else { return nil }
        let nums = name[r].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return nums.count >= 2 ? (nums[0], nums[1]) : nil
    }
}

/// Where each video was left off, kept on this Mac.
enum Progress {
    struct Spot: Codable { var pos: Double; var dur: Double; var at: Date; var titleID: String; var label: String }

    private static let key = "progress"
    private static var all: [String: Spot] = {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode([String: Spot].self, from: d) else { return [:] }
        return s
    }()

    static func spot(_ file: String) -> Spot? { return all[file] }

    static func save(_ file: String, pos: Double, dur: Double, titleID: String, label: String) {
        guard pos.isFinite, dur.isFinite, dur > 0 else { return }
        if pos > dur * 0.95 || dur - pos < 60 { all[file] = nil } else if pos > 30 {
            all[file] = Spot(pos: pos, dur: dur, at: Date(), titleID: titleID, label: label)
        } else { return }
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// Videos started and not finished, newest first.
    static func continueWatching() -> [(file: String, spot: Spot)] {
        return all.map { ($0.key, $0.value) }.sorted { $0.1.at > $1.1.at }
    }

    static func forget(_ file: String) {
        all[file] = nil
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: key) }
    }
}
