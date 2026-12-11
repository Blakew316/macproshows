import AppKit

/// The app's one place on this Mac: Applications. A copy opened from anywhere else (unzipped in iCloud Drive or
/// Downloads) puts itself there, over whatever is there, and that one is opened; this one quits. So putting a build
/// on the Mac Pro by hand is two double-clicks, and it can't be left running beside a dead one in Applications
/// (what `Settle` tells of). It also keeps the two marks the update goes by: the last build that came up here, and
/// the one that didn't.
enum Home {
    /// (`-appSupport <folder>` and `-appPlace <path>`: somewhere else, for trying this on the Mac that builds it.
    /// The launch check's mark goes in the check's own folder: it shows that this build, as built, says it came up.)
    static let support: URL = {
        if let p = Check.folder ?? UserDefaults.standard.string(forKey: "appSupport") { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Woodruff Watch")
    }()
    static var place: String { return UserDefaults.standard.string(forKey: "appPlace") ?? "/Applications/Woodruff Watch.app" }
    /// The build before this one, kept by the update that brought this one (not named as an app, so macOS doesn't
    /// take it for a second Woodruff Watch).
    static var kept: String { return support.appendingPathComponent("before").path }
    static var mark: String { return support.appendingPathComponent("opened").path }
    static var failedMark: String { return support.appendingPathComponent("failed").path }
    static var opened: Int? { return Settle.number(try? String(contentsOfFile: mark, encoding: .utf8)) }
    /// The build that was put in and didn't come up here: the one before it was put back.
    static var failed: Int? { return Settle.number(try? String(contentsOfFile: failedMark, encoding: .utf8)) }

    private static func build(at app: String) -> Int? {
        let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
        return Int(info?["CFBundleVersion"] as? String ?? "")
    }

    private static func same(_ path: String) -> String { return URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    /// Runs [program] and waits for it. True when it ended well.
    private static func run(_ program: String, _ arguments: [String]) -> Bool {
        let p = Process()
        p.launchPath = program
        p.arguments = arguments
        p.launch()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// The app at [here] copied over the one at [place]. By this app itself, which reads its own files wherever it
    /// was opened (a program started for it might not be let into iCloud Drive or Downloads). All of it is copied
    /// beside the place first, so the one in the place is whole until its contents are changed for the new; what was
    /// there is set aside until the new is in, and put back if it can't be. The folder itself stays, and the Dock
    /// keeps its icon.
    private static func copy(_ here: String, into place: String) throws {
        let fm = FileManager.default
        let beside = (place as NSString).deletingLastPathComponent
        let coming = beside + "/.Woodruff Watch.coming", going = beside + "/.Woodruff Watch.going"
        try? fm.removeItem(atPath: coming)
        try? fm.removeItem(atPath: going)
        defer {
            try? fm.removeItem(atPath: coming)
            try? fm.removeItem(atPath: going)
        }
        try fm.copyItem(atPath: here, toPath: coming)
        try fm.createDirectory(atPath: place, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: going, withIntermediateDirectories: true)
        let old = try fm.contentsOfDirectory(atPath: place)
        do {
            for item in old { try fm.moveItem(atPath: place + "/" + item, toPath: going + "/" + item) }
            for item in try fm.contentsOfDirectory(atPath: coming) { try fm.moveItem(atPath: coming + "/" + item, toPath: place + "/" + item) }
        } catch {
            for item in (try? fm.contentsOfDirectory(atPath: place)) ?? [] where fm.fileExists(atPath: going + "/" + item) {
                try? fm.removeItem(atPath: place + "/" + item)
            }
            for item in (try? fm.contentsOfDirectory(atPath: going)) ?? [] { try? fm.moveItem(atPath: going + "/" + item, toPath: place + "/" + item) }
            throw error
        }
    }

    /// As the app opens, before anything else of it starts. Comes back only in a copy that stays where it is.
    static func settle() {
        guard !Check.on else { return }
        let here = Updater.home, place = Home.place
        let move = Settle.move(here: same(here), place: same(place), build: Updater.current, there: build(at: place),
                               opened: opened, stay: UserDefaults.standard.bool(forKey: "stay"),
                               dev: (here as NSString).lastPathComponent == "Shows.app",
                               writable: FileManager.default.isWritableFile(atPath: (place as NSString).deletingLastPathComponent))
        switch move {
        case .stay:
            return
        case .open:
            Log.note("opened at \(here): the one at \(place) is opened instead")
        case .install:
            // One running from the place is closed first.
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where other.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                other.forceTerminate()
            }
            do { try copy(here, into: place) } catch {
                Log.tell("opened at \(here), and couldn't be copied into \(place) (\(error.localizedDescription)): running where it is")
                return
            }
            _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", place])
            Log.note("opened at \(here): copied into \(place), which is opened instead")
        }
        Log.wait()
        // Opened once this copy has quit: macOS then has only the one in the place to open.
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done; open \(Settle.q(place))"
        _ = run("/bin/sh", ["-c", "nohup sh -c \(Settle.q(script)) >/dev/null 2>&1 &"])
        exit(0)
    }

    /// Two seconds after the app has opened: this build came up here. The update that brought it is waiting for
    /// this (`Settle.update`), and puts the build before it back when it isn't written.
    static func cameUp() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? "\(Updater.current)\n".write(toFile: mark, atomically: true, encoding: .utf8)
        if let failed = failed, failed > Updater.current {
            Log.tell("build \(failed) was put in and didn't open here: build \(Updater.current) was put back, and waits for a newer one", untilTaken: true)
        }
    }
}
