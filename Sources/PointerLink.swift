import AppKit

/// Woodruff Watch Pointer (pointer/main.c): the small app that moves the pointer and types for the phone, and reads
/// and fills other apps' text boxes. macOS's Accessibility permission is given to it once and kept, because it's
/// installed again only when its own code changes (Woodruff Watch itself changes with every update, and would lose
/// the permission each time). It's put in ~/Library/Application Support/Woodruff Watch, started by itself (so the
/// permission is its own), and talked to through a socket there.
enum PointerLink {
    private static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Woodruff Watch")
    private static let installed = dir.appendingPathComponent("Woodruff Watch Pointer.app")
    private static let socketPath = dir.appendingPathComponent("pointer.sock").path
    private static let queue = DispatchQueue(label: "pointer")
    private static var fd: Int32 = -1
    private static var launched = Date.distantPast
    /// When it was last started again because it answered without the permission working.
    private static var restarted = Date.distantPast
    private static var restarts = 0

    /// Its permission, and the text box with the focus elsewhere, as last asked (`refresh`).
    private(set) static var trusted = false
    /// The helper answered the last time it was asked (false: it isn't running, or couldn't be started).
    private(set) static var answering = false
    private(set) static var focus: [String: Any]?

    /// Put in place (when this build's differs from the one there) and started.
    static func start() {
        queue.async {
            install()
            _ = connect()
        }
    }

    private static func version(_ app: URL) -> String? {
        return NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    private static func install() {
        guard let bundled = Bundle.main.url(forResource: "Woodruff Watch Pointer", withExtension: "app"),
              let want = version(bundled), version(installed) != want else { return }
        Log.note("installing the pointer helper \(want)")
        // The old one stops first (it would keep the socket).
        let kill = Process()
        kill.launchPath = "/usr/bin/pkill"
        kill.arguments = ["-f", installed.path + "/Contents/MacOS/Pointer"]
        kill.launch(); kill.waitUntilExit()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: installed)
        do { try FileManager.default.copyItem(at: bundled, to: installed) } catch { Log.note("couldn't install the pointer helper: \(error.localizedDescription)") }
        closeSocket()
    }

    private static func stop() {
        let kill = Process()
        kill.launchPath = "/usr/bin/pkill"
        kill.arguments = ["-f", installed.path + "/Contents/MacOS/Pointer"]
        kill.launch(); kill.waitUntilExit()
        closeSocket()
        usleep(300_000)
    }

    private static func closeSocket() {
        if fd >= 0 { close(fd) }
        fd = -1
    }

    /// Connected (on `queue`); the helper started when it doesn't answer.
    private static func connect() -> Bool {
        if fd >= 0 { return true }
        for attempt in 0..<12 {
            let s = socket(AF_UNIX, SOCK_STREAM, 0)
            guard s >= 0 else { return false }
            var on: Int32 = 1
            setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let path = Array(socketPath.utf8CString)
            withUnsafeMutableBytes(of: &addr.sun_path) { raw in
                for (i, b) in path.prefix(raw.count - 1).enumerated() { raw[i] = UInt8(bitPattern: b) }
            }
            let ok = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            if ok == 0 { fd = s; return true }
            close(s)
            if attempt == 0, Date().timeIntervalSince(launched) > 20 {
                launched = Date()
                let open = Process()
                open.launchPath = "/usr/bin/open"
                open.arguments = ["-g", "-j", installed.path]
                open.launch(); open.waitUntilExit()
            }
            usleep(250_000)
        }
        return false
    }

    private static func write(_ line: String) -> Bool {
        guard connect() else { return false }
        let data = Array((line + "\n").utf8)
        let n = data.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
        if n != data.count { closeSocket(); return false }
        return true
    }

    private static func readLine() -> String? {
        var out = [UInt8]()
        var c: UInt8 = 0
        while Darwin.read(fd, &c, 1) == 1 {
            if c == 10 { return String(decoding: out, as: UTF8.self) }
            out.append(c)
        }
        closeSocket()
        return nil
    }

    /// A command, in the order sent.
    static func send(_ line: String) {
        queue.async { if !write(line) { _ = write(line) } }
    }

    /// Its permission and the focused text box asked again (each second, from Remote).
    static func refresh() {
        queue.async {
            guard write("trusted"), let t = readLine() else {
                DispatchQueue.main.async { answering = false; trusted = false; focus = nil }
                return
            }
            let isTrusted = t == "1"
            var box: [String: Any]?
            if isTrusted, write("focus"), let f = readLine(), f != "none" {
                let parts = f.split(separator: " ").map(String.init)
                if parts.count == 3 {
                    box = ["label": unhex(parts[0]), "text": unhex(parts[1]), "secure": parts[2] == "1"]
                }
            }
            DispatchQueue.main.async { answering = true; trusted = isTrusted; focus = box }
            // Running without the permission: on older macOS, one given while it runs only takes once it starts
            // again. So it's started again, once a minute at most, until it has it.
            // (Three times at most: each start may show macOS's own prompt when it really hasn't got it.)
            if !isTrusted, restarts < 3, Date().timeIntervalSince(restarted) > 60 {
                restarted = Date()
                restarts += 1
                Log.note("the pointer helper hasn't got Accessibility; starting it again")
                stop()
                launched = .distantPast
                _ = connect()
            }
        }
    }

    static func hex(_ s: String) -> String { return s.utf8.map { String(format: "%02x", $0) }.joined() }

    private static func unhex(_ h: String) -> String {
        guard h != "-" else { return "" }
        var bytes = [UInt8]()
        var i = h.startIndex
        while i < h.endIndex, let j = h.index(i, offsetBy: 2, limitedBy: h.endIndex) {
            if let b = UInt8(h[i..<j], radix: 16) { bytes.append(b) }
            i = j
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
