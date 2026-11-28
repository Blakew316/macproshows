import AppKit

/// Keeps the app up to date by itself from the Mac Studio (relay/relay.py there serves the newest build at /app):
/// looked at as the app opens and every six hours. A newer build is downloaded, unpacked, put in this app's place,
/// and opened; never while a film is playing (then it waits for the next look).
enum Updater {
    static var current: Int { return Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    private static var timer: Timer?
    static var busy: () -> Bool = { false }

    static func start() {
        guard !Check.on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { look() }
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { _ in look() }
    }

    static func look() {
        // (Run from where the download was opened, macOS runs a copy elsewhere that can't be replaced.)
        let here = Bundle.main.bundlePath
        guard !here.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: (here as NSString).deletingLastPathComponent) else {
            Log.note("can't update in place at \(here): move the app into Applications")
            return
        }
        Studio.find { host in
            guard let host = host else { return }
            fetch("http://\(host):8790/app")
        }
    }

    private static func fetch(_ base: String) {
        URLSession.shared.dataTask(with: URL(string: base + "/version")!) { data, resp, _ in
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let j = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? nil,
                  let build = j["build"] as? Int else { Log.note("no version from \(base)"); return }
            guard build > current else { return }
            Log.note("build \(build) is ready; downloading")
            URLSession.shared.downloadTask(with: URL(string: base + "/download")!) { file, resp, _ in
                guard (resp as? HTTPURLResponse)?.statusCode == 200, let file = file else { Log.note("the download failed"); return }
                let work = FileManager.default.temporaryDirectory.appendingPathComponent("woodruff-watch-update-\(build)")
                try? FileManager.default.removeItem(at: work)
                try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let zip = work.appendingPathComponent("app.zip")
                try? FileManager.default.moveItem(at: file, to: zip)
                let unzip = Process()
                unzip.launchPath = "/usr/bin/ditto"
                unzip.arguments = ["-x", "-k", zip.path, work.path]
                unzip.launch()
                unzip.waitUntilExit()
                guard unzip.terminationStatus == 0,
                      let app = (try? FileManager.default.contentsOfDirectory(atPath: work.path))?.first(where: { $0.hasSuffix(".app") }) else { Log.note("couldn't unpack the download"); return }
                DispatchQueue.main.async { install(work.appendingPathComponent(app).path, build: build) }
            }.resume()
        }.resume()
    }

    /// Puts [newApp] in this app's place once this one has quit, and opens it.
    private static func install(_ newApp: String, build: Int) {
        guard !busy() else { Log.note("a film is playing; updating at the next look"); return }
        Log.note("installing build \(build) and opening it again")
        let here = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        func q(_ s: String) -> String { return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done; rm -rf \(q(here)) && mv \(q(newApp)) \(q(here)) && open \(q(here))"
        let p = Process()
        p.launchPath = "/bin/sh"
        p.arguments = ["-c", "nohup sh -c \(q(script)) >/dev/null 2>&1 &"]
        p.launch()
        p.waitUntilExit()
        NSApp.terminate(nil)
    }
}
