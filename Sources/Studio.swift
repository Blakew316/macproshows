import Foundation

/// The Mac Studio on the home network (its converter and the app's updates, relay/relay.py there): asked for by its
/// name, then by its addresses, the first that answers kept. (By name alone it was never found from the Mac Pro, and
/// the app never updated itself.)
enum Studio {
    static let candidates = ["Blakes-Mac-Studio.local", "192.168.68.50", "192.168.68.91"]
    private static var found: String?
    /// Its own line to the Mac Studio, so a look for it waits behind nothing else the app asks for.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }()

    /// The address that answers, on the main thread; nil when none does ([quiet]: without a line in the log).
    static func find(quiet: Bool = false, _ done: @escaping (String?) -> Void) {
        if let f = found { done(f); return }
        let list = (UserDefaults.standard.string(forKey: "studio").map { [$0] } ?? []) + candidates
        func ask(_ i: Int) {
            guard i < list.count else {
                if !quiet { Log.note("the Mac Studio didn't answer at \(list.joined(separator: ", "))") }
                DispatchQueue.main.async { done(nil) }
                return
            }
            var r = URLRequest(url: URL(string: "http://\(list[i]):8790/ping")!)
            r.timeoutInterval = 4
            session.dataTask(with: r) { _, resp, _ in
                if (resp as? HTTPURLResponse)?.statusCode == 200 {
                    found = list[i]
                    DispatchQueue.main.async { done(list[i]) }
                } else {
                    ask(i + 1)
                }
            }.resume()
        }
        ask(0)
    }

    /// A new Google sign-in for the film the Mac Studio is converting (relay.py's /token): it asks Google for the
    /// film's pieces with the one it was handed, which lasts an hour at most. Sent and forgotten.
    static func lend(_ file: String) {
        Google.token(atLeast: 30 * 60) { t in
            guard case .success(let token) = t, let host = found, let url = URL(string: "http://\(host):8790/token?id=\(file)") else { return }
            var r = URLRequest(url: url)
            r.setValue("Bearer \(token.text)", forHTTPHeaderField: "Authorization")
            r.timeoutInterval = 10
            session.dataTask(with: r).resume()
        }
    }

    /// Why the Mac Studio's conversion of [file] stopped, when Google stopped sending it the film (relay.py's /why):
    /// Google's word for it and what it said, on the main thread. nil when that isn't why (the film ended), or the
    /// Mac Studio doesn't say within four seconds.
    static func why(_ file: String, _ done: @escaping (DrivePieces.Word?, String) -> Void) {
        guard let host = found, let url = URL(string: "http://\(host):8790/why?id=\(file)") else { done(nil, ""); return }
        var r = URLRequest(url: url)
        r.timeoutInterval = 4
        session.dataTask(with: r) { data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
            let word = (j?["word"] as? String).flatMap { DrivePieces.Word(rawValue: $0) }
            DispatchQueue.main.async { done(word, (j?["said"] as? String) ?? "") }
        }.resume()
    }

    /// Asked for again next time (it moved, or was off).
    static func forget() { found = nil }

    /// The address a film is about to be held for, on the main thread: the kept one is asked once more first (three
    /// seconds), and looked for afresh when it doesn't answer. (A Mac Studio that went off after it was found was
    /// asked for the film unasked, and the film stood still until macOS gave up on it, over a minute.)
    static func sure(_ done: @escaping (String?) -> Void) {
        guard let kept = found else { find(done); return }
        var r = URLRequest(url: URL(string: "http://\(kept):8790/ping")!)
        r.timeoutInterval = 3
        session.dataTask(with: r) { _, resp, _ in
            let answers = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                if answers { done(kept); return }
                found = nil
                find(done)
            }
        }.resume()
    }

    /// [words] into the Mac Studio's own log (relay.py's /note; ~/Library/Logs/macproshows-relay.log there), so how
    /// films play on this Mac can be read where the app is built: nobody has to sit at the Mac Pro. Sent and
    /// forgotten: a Mac Studio that's off, or an older converter that doesn't know /note, changes nothing here.
    /// [untilTaken]: sent again every ten minutes until the Mac Studio has taken it (what this Mac is, said once as
    /// the app starts: it was lost whenever the converter there was off, or still the older one, at that moment).
    static func tell(_ words: String, untilTaken: Bool = false) { send(words, untilTaken: untilTaken, again: false) }

    private static func send(_ words: String, untilTaken: Bool, again: Bool) {
        func later() {
            guard untilTaken else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 600) { Studio.send(words, untilTaken: true, again: true) }
        }
        // Asked again, a Mac Studio that still doesn't answer isn't written down each time.
        find(quiet: again) { host in
            guard let host = host else { later(); return }
            guard var c = URLComponents(string: "http://\(host):8790/note") else { return }
            c.queryItems = [URLQueryItem(name: "words", value: String(words.prefix(400)))]
            guard let url = c.url else { return }
            var r = URLRequest(url: url)
            r.timeoutInterval = 5
            session.dataTask(with: r) { _, resp, _ in
                if (resp as? HTTPURLResponse)?.statusCode == 200 { return }
                // No answer at all from the address kept: the next try looks for the Mac Studio afresh.
                if untilTaken, resp == nil { DispatchQueue.main.async { found = nil } }
                later()
            }.resume()
        }
    }
}

/// What the app did that's worth knowing later (updates, the Mac Studio not answering, how films above 1080p played),
/// in ~/Library/Logs/Woodruff Watch.log on this Mac.
enum Log {
    private static let url: URL = {
        let d = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("Woodruff Watch.log")
    }()
    private static let queue = DispatchQueue(label: "log")

    static func note(_ words: String) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(f.string(from: Date())) build \(Updater.current): \(words)\n"
        queue.async {
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
            else { try? line.write(to: url, atomically: true, encoding: .utf8) }
        }
    }

    /// Until everything noted so far is written (the app is about to quit).
    static func wait() { queue.sync {} }

    /// Noted here, and told to the Mac Studio's log too (how a film played: `Studio.tell`).
    static func tell(_ words: String, untilTaken: Bool = false) {
        note(words)
        Studio.tell("build \(Updater.current): \(words)", untilTaken: untilTaken)
    }
}
