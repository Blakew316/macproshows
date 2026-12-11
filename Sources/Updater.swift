import AppKit

/// Keeps the app up to date by itself, looked at as the app opens and every ten minutes. The newest build is at the
/// Mac Studio, on the home network (relay/relay.py) and from anywhere (relay/remote.py, through Tailscale Funnel), and
/// in iCloud Drive ("Woodruff Watch for Mac Pro.zip"): asked for in that order. A newer build is unpacked, put in this app's place and opened; never while a film is playing (then
/// it waits for the next look).
enum Updater {
    static var current: Int { return Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    private static var timer: Timer?
    /// When the look that's going began. One that began a quarter of an hour ago never came back, and the next
    /// starts afresh. (Kept as yes or no, a look that never came back stopped every look after it until the app was
    /// opened again: the Mac Pro asked for nothing after its first look.)
    private static var began: Date?
    private static var working: Bool { return began.map { Date().timeIntervalSince($0) < 15 * 60 } ?? false }
    private static var lastLook = Date.distantPast
    static var busy: () -> Bool = { false }
    /// Its own line, waiting behind nothing else the app asks for.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 10 * 60
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// (`-updateZip <path>` reads another copy instead, for testing this route on a Mac whose iCloud Drive asks first.)
    static var cloudZip: URL {
        if let p = UserDefaults.standard.string(forKey: "updateZip") { return URL(fileURLWithPath: p) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Woodruff Watch for Mac Pro.zip")
    }

    static func start() {
        guard !Check.on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            look()
            // And whenever the app is come back to (a minute apart at most): not the timer alone.
            NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationDidBecomeActiveNotification"), object: nil, queue: .main) { _ in look() }
        }
        // (Made the way build 82 made it. Put on the run loop by hand, it had the app ask macOS for the run loop's
        // own names, which no build seen open on the Mac Pro had asked for: build.sh, asked.txt.)
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { _ in look() }
    }

    /// Where this app really is. Opened straight from a download, macOS runs it from a read-only copy elsewhere
    /// ("App Translocation"): the update goes where the download is instead.
    static var home: String {
        let here = Bundle.main.bundlePath
        guard here.contains("/AppTranslocation/"),
              let sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW),
              let sym = dlsym(sec, "SecTranslocateCreateOriginalPathForURL") else { return here }
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let original = unsafeBitCast(sym, to: Original.self)
        guard let url = original(URL(fileURLWithPath: here) as CFURL, nil)?.takeRetainedValue() as URL? else { return here }
        return url.path
    }

    /// [force]: now, however lately it last looked (a film has just closed; the phone's side asked).
    static func look(force: Bool = false) {
        guard !Check.on, !working, force || Date().timeIntervalSince(lastLook) > 60 else { return }
        lastLook = Date()
        let target = home
        guard FileManager.default.isWritableFile(atPath: (target as NSString).deletingLastPathComponent) else {
            Log.tell("can't update in place at \(target): move the app into Applications")
            return
        }
        began = Date()
        // (A zip named by hand is the only place looked: Tests/update/run.sh.)
        if UserDefaults.standard.string(forKey: "updateZip") != nil { fromCloud(); return }
        // The Mac Studio at home; else the Mac Studio from anywhere (Tailscale Funnel, behind the remote's key);
        // else iCloud Drive.
        func outside() {
            if let base = Remote.base, let key = Remote.key {
                fetch(base + "/app", key: key) { done in if !done { fromCloud() } }
            } else {
                fromCloud()
            }
        }
        Studio.find { host in
            if let host = host {
                fetch("http://\(host):8790/app") { done in if !done { outside() } }
            } else {
                outside()
            }
        }
    }

    private static func finish() { DispatchQueue.main.async { began = nil } }

    /// From the Mac Studio; [then] says whether that settled it (false: try iCloud Drive).
    private static func fetch(_ base: String, key: String? = nil, then: @escaping (Bool) -> Void) {
        func ask(_ path: String) -> URLRequest {
            var r = URLRequest(url: URL(string: base + path)!)
            r.timeoutInterval = 30
            if let k = key { r.setValue(k, forHTTPHeaderField: "X-Remote-Key") }
            return r
        }
        session.dataTask(with: ask("/version")) { data, resp, _ in
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? nil,
                  let build = j["build"] as? Int else { Log.note("no version from \(base)"); then(false); return }
            guard Settle.takes(build, current: current, failed: Home.failed) else { finish(); then(true); return }
            Log.note("build \(build) is ready at \(base); downloading")
            session.downloadTask(with: ask("/download")) { file, resp, _ in
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let file = file else { Log.note("the download failed"); then(false); return }
                let ok = unpack(file, move: true, expect: build)
                then(ok)
            }.resume()
        }.resume()
    }

    /// From iCloud Drive: read only when the zip there changed since the last look.
    private static func fromCloud() {
        DispatchQueue.global().async {
            let fm = FileManager.default
            let zip = cloudZip
            guard fm.fileExists(atPath: zip.path) else {
                // Kept only in iCloud for now (a placeholder): asked for, and looked at again in a few minutes.
                let placeholder = zip.deletingLastPathComponent().appendingPathComponent("." + zip.lastPathComponent + ".icloud")
                if fm.fileExists(atPath: placeholder.path) {
                    try? fm.startDownloadingUbiquitousItem(at: zip)
                    Log.note("asked iCloud Drive for the newest build")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 180) { look() }
                } else {
                    Log.note("no build in iCloud Drive (is iCloud Drive on, with the family's Apple ID?)")
                }
                finish()
                return
            }
            Log.note("looking at \(zip.lastPathComponent) in iCloud Drive")
            let a = try? fm.attributesOfItem(atPath: zip.path)
            let stamp = "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\((a?[.size] as? NSNumber)?.int64Value ?? 0)"
            guard stamp != UserDefaults.standard.string(forKey: "cloudStamp.\(current)") else { finish(); return }
            if !unpack(zip, move: false, expect: nil) {
                UserDefaults.standard.set(stamp, forKey: "cloudStamp.\(current)")
                finish()
            }
        }
    }

    /// Unpacks [zip] and installs it when it's newer than this build (or than [expect]). True when it installs.
    private static func unpack(_ zip: URL, move: Bool, expect: Int?) -> Bool {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("woodruff-watch-update")
        try? fm.removeItem(at: work)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        let copy = work.appendingPathComponent("app.zip")
        do { if move { try fm.moveItem(at: zip, to: copy) } else { try fm.copyItem(at: zip, to: copy) } }
        catch { Log.note("couldn't read the update: \(error.localizedDescription)"); return false }
        let unzip = Process()
        unzip.launchPath = "/usr/bin/ditto"
        unzip.arguments = ["-x", "-k", copy.path, work.path]
        unzip.launch()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              let name = (try? fm.contentsOfDirectory(atPath: work.path))?.first(where: { $0.hasSuffix(".app") }) else {
            Log.note("couldn't unpack the update"); return false
        }
        let app = work.appendingPathComponent(name)
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let build = Int(info?["CFBundleVersion"] as? String ?? "") ?? 0
        guard build > current else { Log.note("the build there is \(build): nothing newer"); return false }
        guard Settle.takes(build, current: current, failed: Home.failed) else {
            Log.note("build \(build) didn't open here before: waiting for a newer one"); return false
        }
        DispatchQueue.main.async { install(app.path, build: build) }
        return true
    }

    /// Puts [newApp] in this app's place once this one has quit, and opens it. This build is kept beside it first,
    /// and put back if the new one hasn't said it came up within two minutes (`Settle.update`, `Home.cameUp`):
    /// a build that can't open here no longer leaves this Mac with nothing that can fetch a better one.
    private static func install(_ newApp: String, build: Int) {
        began = nil
        guard !busy() else { Log.tell("a film is playing: build \(build) goes in once it has closed"); return }
        Log.tell("installing build \(build) and opening it again")
        try? FileManager.default.createDirectory(at: Home.support, withIntermediateDirectories: true)
        let wait = UserDefaults.standard.integer(forKey: "updateWait")
        // (Without the download mark, macOS opens it where it is from now on, so it can update itself again.)
        let script = Settle.update(pid: ProcessInfo.processInfo.processIdentifier, new: newApp, target: home,
                                   kept: Home.kept, mark: Home.mark, failed: Home.failedMark, build: build,
                                   wait: wait > 0 ? wait : 120)
        func q(_ s: String) -> String { return Settle.q(s) }
        let p = Process()
        p.launchPath = "/bin/sh"
        p.arguments = ["-c", "nohup sh -c \(q(script)) >/dev/null 2>&1 &"]
        p.launch()
        p.waitUntilExit()
        NSApp.terminate(nil)
    }
}
