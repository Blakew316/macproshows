import AppKit

/// Posters and stories from The Movie Database, when a TMDB key has been typed in (optional: without one, each title
/// shows Drive's own picture of its video).
enum TMDB {
    static var key: String? { Keychain.get("tmdb.key") ?? BuiltIn.get("tmdb.key") }

    struct Found { var poster: String?; var backdrop: String?; var overview: String?; var year: Int? }

    static func lookUp(_ t: Title, _ done: @escaping (Found?) -> Void) {
        guard let key = key else { done(nil); return }
        let movie = t.kind == "movie"
        var c = URLComponents(string: "https://api.themoviedb.org/3/search/\(movie ? "movie" : "tv")")!
        var items = [URLQueryItem(name: "query", value: t.title), URLQueryItem(name: "include_adult", value: "false")]
        if let y = t.year { items.append(URLQueryItem(name: movie ? "year" : "first_air_date_year", value: String(y))) }
        // A v4 read token (long, starts "ey") goes in the header; a v3 key in the address.
        let bearer = key.hasPrefix("ey")
        if !bearer { items.append(URLQueryItem(name: "api_key", value: key)) }
        c.queryItems = items
        var r = URLRequest(url: c.url!)
        if bearer { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        r.timeoutInterval = 20
        URLSession.shared.dataTask(with: r) { data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
            let first = (j?["results"] as? [[String: Any]])?.first
            let found = first.map { f -> Found in
                let date = (f["release_date"] as? String) ?? (f["first_air_date"] as? String) ?? ""
                return Found(poster: (f["poster_path"] as? String).map { "https://image.tmdb.org/t/p/w342" + $0 },
                             backdrop: (f["backdrop_path"] as? String).map { "https://image.tmdb.org/t/p/w1280" + $0 },
                             overview: f["overview"] as? String, year: Int(date.prefix(4)))
            }
            DispatchQueue.main.async { done(found) }
        }.resume()
    }
}

/// Pictures (posters, backdrops, Drive's video pictures), fetched a few at a time and kept on disk.
final class Images {
    static let shared = Images()

    private let memory = NSCache<NSString, NSImage>()
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; return q }()
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Shows/images", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// [url]'s picture, on the main thread (nil when it can't be had). Drive's pictures need the sign-in.
    func load(_ url: String, _ done: @escaping (NSImage?) -> Void) {
        if let i = memory.object(forKey: url as NSString) { done(i); return }
        let name = String(format: "%016llx", UInt64(bitPattern: Int64(url.hashValue)))
        // (A Drive picture's address changes with each listing: kept under the file's own address instead.)
        let diskName = Self.stableName(url) ?? name
        let path = dir.appendingPathComponent(diskName)
        queue.addOperation {
            if let d = try? Data(contentsOf: path), let img = NSImage(data: d) {
                self.memory.setObject(img, forKey: url as NSString)
                DispatchQueue.main.async { done(img) }
                return
            }
            let fetch = { (token: String?) in
                guard let u = URL(string: url) else { DispatchQueue.main.async { done(nil) }; return }
                var r = URLRequest(url: u)
                if let t = token { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
                r.timeoutInterval = 30
                URLSession.shared.dataTask(with: r) { data, resp, _ in
                    guard (resp as? HTTPURLResponse)?.statusCode == 200, let d = data, let img = NSImage(data: d) else {
                        DispatchQueue.main.async { done(nil) }
                        return
                    }
                    try? d.write(to: path)
                    self.memory.setObject(img, forKey: url as NSString)
                    DispatchQueue.main.async { done(img) }
                }.resume()
            }
            if url.contains("googleusercontent.com") || url.contains("googleapis.com") {
                DispatchQueue.main.async { Google.token { t in fetch(try? t.get()) } }
            } else {
                fetch(nil)
            }
        }
    }

    /// TMDB's pictures keep their address; Drive's change, so they are kept by everything before the size part.
    private static func stableName(_ url: String) -> String? {
        guard !url.contains("image.tmdb.org") else { return nil }
        let base = url.components(separatedBy: "=s").first ?? url
        var h: UInt64 = 1469598103934665603
        for b in base.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(format: "d%016llx", h)
    }
}
