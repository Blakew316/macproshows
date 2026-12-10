import AppKit

/// A look at the window with sample titles, for checking the layout on a Mac where the screen can't be captured:
/// launched with `-check /a/folder`, the window draws itself into pictures there (setup, Movies, a film, TV Shows,
/// a show) and the app quits. Nothing of the family's is read from Google or kept.
///
/// It also tries the app's own line to Google (DriveDoor) in this very build, and writes what came to `door.txt`
/// there: a request without a film's mark is turned away (401), and one with it brings the first two bytes of a
/// public file on Google's servers ("PK": it is a zip), then its first nine megabytes, compared with the same asked
/// of Google directly. No sign-in of anyone's goes with them.
enum Check {
    static let folder = UserDefaults.standard.string(forKey: "check")
    static var on: Bool { return folder != nil }

    static func run(_ main: MainWindow) {
        guard let folder = folder, let w = main.window else { return }
        w.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
        let steps: [(String, () -> Void)] = [
            ("1-movies", { main.checkSection("movie") }),
            ("2-film", { main.checkOpenFirst("movie") }),
            ("3-shows", { main.checkSection("show") }),
            ("4-show", { main.checkOpenFirst("show") }),
            ("5-search", { main.checkSearch(String((Library.shared.movies.first?.title ?? "a").prefix(4))) }),
        ]
        let line = DispatchGroup()
        line.enter()
        Thread.detachNewThread { door(folder); line.leave() }
        var i = 0
        func next() {
            guard i < steps.count else {
                // (The line's answers are waited for, two minutes at most.)
                var quit = false
                func end() { if !quit { quit = true; NSApp.terminate(nil) } }
                line.notify(queue: .main) { end() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 120) { end() }
                return
            }
            let (name, step) = steps[i]; i += 1
            step()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                shot(w, to: "\(folder)/\(name).png")
                next()
            }
        }
        next()
    }

    private static func door(_ folder: String) {
        let door = DriveDoor.shared
        let file = URL(string: "https://dl.google.com/dl/cloudsdk/channels/rapid/google-cloud-sdk.zip")!
        door.source = { _ in file }
        door.signIn = { _ in "none" }
        var lines: [String] = []
        defer { try? (lines.joined(separator: "\n") + "\n").write(toFile: "\(folder)/door.txt", atomically: true, encoding: .utf8) }
        guard let url = door.url(for: "check") else { lines.append("the line didn't open"); return }
        /// (the answer's status, what came): [marked] as the film's own reader asks.
        func get(_ from: URL, _ range: String, marked: Bool) -> (Int, Data?) {
            var r = URLRequest(url: from)
            r.setValue(range, forHTTPHeaderField: "Range")
            r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            r.timeoutInterval = 30
            if marked { door.headers.forEach { r.setValue($0.value, forHTTPHeaderField: $0.key) } }
            let done = DispatchSemaphore(value: 0)
            let box = NSLock()
            var got: (Int, Data?) = (0, nil)
            URLSession(configuration: .ephemeral).dataTask(with: r) { data, answer, _ in
                box.lock()
                got = ((answer as? HTTPURLResponse)?.statusCode ?? 0, data)
                box.unlock()
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 40)
            box.lock(); defer { box.unlock() }
            return got
        }
        lines.append("without a film's mark: \(get(url, "bytes=0-1", marked: false).0)")
        let two = get(url, "bytes=0-1", marked: true)
        let text = two.1.flatMap { $0.count == 2 ? String(data: $0, encoding: .ascii) : nil }
        lines.append("with it, the first two bytes of a file on Google's servers: \(two.0), \(two.1?.count ?? 0) bytes" + (text.map { " (\"\($0)\")" } ?? ""))
        // Nine megabytes from the start, more than the first piece, against the same asked of Google directly.
        let span = "bytes=0-\(9 * 1_048_576 - 1)"
        let mine = get(url, span, marked: true)
        let theirs = get(file, span, marked: false)
        let same = mine.1 != nil && mine.1 == theirs.1
        lines.append("nine megabytes through the line: \(mine.0), \(mine.1?.count ?? 0) bytes, "
            + (same ? "the same as Google sent directly" : "NOT the same as Google sent directly (\(theirs.0), \(theirs.1?.count ?? 0) bytes)"))
        lines.append(door.tally("check").words)
    }

    private static func shot(_ w: NSWindow, to path: String) {
        guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
