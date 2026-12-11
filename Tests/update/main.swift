import AppKit

// A small app that is the real one in the two things Tests/update/run.sh tries on a Mac: it settles into its place
// (Sources/Home.swift) and takes a build (Sources/Updater.swift, Sources/Settle.swift), all three compiled in as
// they are. The rest of the app is stood in for here: no window, nothing of Google's, no line to the phone, and
// what it would note is written to the file the run names (`trialLog`).

enum Check { static let on = false, folder: String? = nil }
enum Remote { static let base: String? = nil, key: String? = nil }
enum Studio { static func find(_ then: @escaping (String?) -> Void) { then(nil) } }

enum Log {
    static func note(_ words: String) {
        guard let path = UserDefaults.standard.string(forKey: "trialLog") else { return }
        let line = "build \(Updater.current): \(words)\n"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
        else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }
    static func tell(_ words: String, untilTaken: Bool = false) { note(words) }
    static func wait() {}
}

final class Delegate: NSObject, NSApplicationDelegate {
    // (As Sources/main.swift does it.)
    func applicationDidFinishLaunching(_ n: Notification) {
        Home.settle()
        Log.note("started at \(Bundle.main.bundlePath)")
        Updater.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Home.cameUp() }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
