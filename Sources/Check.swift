import AppKit

/// A look at the window with sample titles, for checking the layout on a Mac where the screen can't be captured:
/// launched with `-check /a/folder`, the window draws itself into pictures there (setup, Movies, a film, TV Shows,
/// a show) and the app quits. Nothing is read from Google or kept.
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
        var i = 0
        func next() {
            guard i < steps.count else { NSApp.terminate(nil); return }
            let (name, step) = steps[i]; i += 1
            step()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                shot(w, to: "\(folder)/\(name).png")
                next()
            }
        }
        next()
    }

    private static func shot(_ w: NSWindow, to path: String) {
        guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
