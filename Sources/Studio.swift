import Foundation

/// The Mac Studio on the home network (its converter and the app's updates, relay/relay.py there): asked for by its
/// name, then by its addresses, the first that answers kept. (By name alone it was never found from the Mac Pro, and
/// the app never updated itself.)
enum Studio {
    static let candidates = ["Blakes-Mac-Studio.local", "192.168.68.50", "192.168.68.91"]
    private static var found: String?

    /// The address that answers, on the main thread; nil when none does.
    static func find(_ done: @escaping (String?) -> Void) {
        if let f = found { done(f); return }
        let list = (UserDefaults.standard.string(forKey: "studio").map { [$0] } ?? []) + candidates
        func ask(_ i: Int) {
            guard i < list.count else { Log.note("the Mac Studio didn't answer at \(list.joined(separator: ", "))"); DispatchQueue.main.async { done(nil) }; return }
            var r = URLRequest(url: URL(string: "http://\(list[i]):8790/ping")!)
            r.timeoutInterval = 4
            URLSession.shared.dataTask(with: r) { _, resp, _ in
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

    /// Asked for again next time (it moved, or was off).
    static func forget() { found = nil }
}

/// What the app did that's worth knowing later (updates, the Mac Studio not answering), in
/// ~/Library/Logs/Woodruff Watch.log on this Mac.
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
}
