import Foundation

/// Google Drive, read only: listing folders and handing a film's address to the player.
enum Drive {
    struct File {
        let id: String
        let name: String
        let mimeType: String
        let size: Int64
        let created: String
        let thumbnail: String?
        let durationMs: Double?
        let width: Int?
        let height: Int?

        /// Bigger than 1080p: too much for the Mac Pro to play itself (`PlayerWindow` has the Mac Studio convert it).
        var tooBig: Bool { return (width ?? 0) > 1920 || (height ?? 0) > 1088 }

        var isFolder: Bool { return mimeType == "application/vnd.google-apps.folder" }
        var isVideo: Bool {
            if mimeType.hasPrefix("video/") { return true }
            let ext = (name as NSString).pathExtension.lowercased()
            return ["mp4", "m4v", "mov", "mkv", "avi", "wmv", "ts", "m2ts", "webm"].contains(ext)
        }
    }

    static let fields = "nextPageToken,files(id,name,mimeType,size,createdTime,thumbnailLink,videoMediaMetadata(durationMillis,width,height))"

    /// Every file matching [q], all pages; [done] on the main thread.
    static func files(_ q: String, fields: String = Drive.fields, limit: Int? = nil, _ done: @escaping (Result<[File], Error>) -> Void) {
        var all: [File] = []
        func page(_ token: String?) {
            var c = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "fields", value: fields),
                         URLQueryItem(name: "pageSize", value: String(min(limit ?? 1000, 1000))),
                         URLQueryItem(name: "supportsAllDrives", value: "true"),
                         URLQueryItem(name: "includeItemsFromAllDrives", value: "true"),
                         URLQueryItem(name: "corpora", value: "allDrives")]
            if let t = token { items.append(URLQueryItem(name: "pageToken", value: t)) }
            c.queryItems = items
            get(c.url!) { result in
                switch result {
                case .failure(let e): done(.failure(e))
                case .success(let j):
                    for f in (j["files"] as? [[String: Any]]) ?? [] {
                        let meta = f["videoMediaMetadata"] as? [String: Any]
                        all.append(File(id: f["id"] as? String ?? "", name: f["name"] as? String ?? "",
                                        mimeType: f["mimeType"] as? String ?? "",
                                        size: Int64(f["size"] as? String ?? "") ?? 0,
                                        created: f["createdTime"] as? String ?? "",
                                        thumbnail: f["thumbnailLink"] as? String,
                                        durationMs: (meta?["durationMillis"] as? String).flatMap { Double($0) },
                                        width: meta?["width"] as? Int, height: meta?["height"] as? Int))
                    }
                    if let next = j["nextPageToken"] as? String, limit.map({ all.count < $0 }) ?? true { page(next) } else { done(.success(all)) }
                }
            }
        }
        page(nil)
    }

    static func children(_ folder: String, _ done: @escaping (Result<[File], Error>) -> Void) {
        files("\(quoted(folder)) in parents and trashed = false", done)
    }

    /// The folder called one of [names], at the top of My Drive first, then anywhere.
    static func findFolder(_ names: [String], _ done: @escaping (String?) -> Void) {
        let folder = "mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        var tries: [String] = []
        for n in names { tries.append("\(folder) and name = \(quoted(n)) and 'root' in parents") }
        for n in names { tries.append("\(folder) and name = \(quoted(n))") }
        func next(_ i: Int) {
            guard i < tries.count else { done(nil); return }
            files(tries[i], fields: "files(id,name,mimeType)", limit: 1) { r in
                if case .success(let list) = r, let f = list.first { done(f.id) } else { next(i + 1) }
            }
        }
        next(0)
    }

    static func mediaURL(_ id: String) -> URL {
        return URL(string: "https://www.googleapis.com/drive/v3/files/\(id)?alt=media&supportsAllDrives=true")!
    }

    /// A JSON answer from Drive, with the sign-in; asked once more with a new token when Google turns the old one down.
    static func get(_ url: URL, retried: Bool = false, _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        Google.token { t in
            switch t {
            case .failure(let e): done(.failure(e))
            case .success(let token):
                var r = URLRequest(url: url)
                r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                r.timeoutInterval = 30
                URLSession.shared.dataTask(with: r) { data, resp, err in
                    DispatchQueue.main.async {
                        if let err = err { done(.failure(err)); return }
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        if code == 401, !retried { Google.dropToken(); get(url, retried: true, done); return }
                        guard code == 200, let d = data, let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                            done(.failure(Google.Failure("Google Drive answered \(code).")))
                            return
                        }
                        done(.success(j))
                    }
                }.resume()
            }
        }
    }

    static func quoted(_ s: String) -> String {
        return "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"
    }
}
