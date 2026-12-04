import AppKit
import SystemConfiguration

/// The Mac itself, as the phone needs to know it and as the phone asks things of it: whether its screen is locked
/// or dark, waking its display, sending it to sleep, locking it, keeping it awake, and where it is on the home
/// network (what macOS's tools print of that is read by Lan.swift). What's on the screen is the helper's business
/// (ControlLink.swift); this is the machine under it.
enum Power {
    /// This Mac's place on the home network, as last looked: its cards in use, whether it wakes when the network
    /// calls it (nil: macOS didn't say), and its name there ("Mac-Pro.local").
    struct Network {
        var cards: [Lan.Card] = []
        var wakes: Bool?
        var name: String?
    }

    private static let guarding = NSLock()
    private static var known = Network()
    private static let looking = DispatchQueue(label: "network look", qos: .utility)
    private static var responsive: NSObjectProtocol?
    private static var awake: NSObjectProtocol?
    private static var timer: Timer?

    static var network: Network {
        guarding.lock(); defer { guarding.unlock() }
        return known
    }

    /// Once, when the remote starts: this app is never napped (with no window in front, macOS would take it for
    /// idle and let the phone's commands wait their turn; the Mac may still go to sleep), staying awake is as it
    /// was left, and the network is looked at now and each minute.
    static func start() {
        responsive = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                           reason: "Answering the phone remote")
        stayAwake = UserDefaults.standard.bool(forKey: "stayAwake")
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in look() }
    }

    /// Looks at the network again, in the background (macOS's tools are run for it).
    static func look() {
        looking.async {
            var now = Network()
            now.cards = Lan.cards(ifconfig: output("/sbin/ifconfig", []) ?? "")
            now.wakes = Lan.wakes(pmset: output("/usr/bin/pmset", ["-g"]) ?? "")
            now.name = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
            guarding.lock()
            known = now
            guarding.unlock()
        }
    }

    /// Whether the screen is locked, as macOS itself says. Safe to ask from any thread.
    static var locked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    /// Whether the display is dark (asleep, the Mac itself awake).
    static var displayAsleep: Bool {
        return CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// Whether this Mac is kept from going to sleep by itself, so the phone always finds it (its display still
    /// sleeps). Kept from one launch to the next.
    static var stayAwake: Bool {
        get { return awake != nil }
        set {
            if newValue, awake == nil {
                awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Kept awake for the phone remote")
            }
            if !newValue, let held = awake {
                ProcessInfo.processInfo.endActivity(held)
                awake = nil
            }
            UserDefaults.standard.set(newValue, forKey: "stayAwake")
        }
    }

    /// Lights the display, as touching a key would. (A Mac that's asleep can't be asked: the Mac Studio wakes
    /// that, see relay/wol.py.)
    static func wake() {
        run("/usr/bin/caffeinate", ["-u", "-t", "5"])
    }

    static func sleep() {
        run("/usr/bin/pmset", ["sleepnow"])
    }

    static func displaySleep() {
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// Locks the screen at once, as Lock Screen in the Apple menu does. macOS has no public way to ask for that,
    /// so its own is used where it's found, and otherwise the menu's keys (Control-Command-Q) are struck.
    static func lock() {
        typealias Lock = @convention(c) () -> Int32
        if let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let found = dlsym(login, "SACLockScreenImmediate") {
            _ = unsafeBitCast(found, to: Lock.self)()
        } else {
            ControlLink.send(["key 12 140000"])
        }
    }

    /// Opens one of macOS's own apps by name ("Mission Control").
    static func open(app: String) {
        run("/usr/bin/open", ["-a", app])
    }

    /// Shows the Energy Saver settings on this Mac, where "Wake for network access" is.
    static func showEnergy() {
        run("/usr/bin/open", ["/System/Library/PreferencePanes/EnergySaver.prefPane"])
    }

    /// Shows the Accessibility list in Security & Privacy on this Mac, where the helper is given its permission.
    static func showAccessibility() {
        run("/usr/bin/open", ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"])
    }

    /// Runs one of macOS's tools, waiting for it to finish only when [wait]. Nothing happens when it isn't there.
    static func run(_ path: String, _ arguments: [String], wait: Bool = false) {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: path)
        tool.arguments = arguments
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return }
        if wait { tool.waitUntilExit() }
    }

    /// What one of macOS's tools prints; nil when it isn't there.
    private static func output(_ path: String, _ arguments: [String]) -> String? {
        let tool = Process()
        let pipe = Pipe()
        tool.executableURL = URL(fileURLWithPath: path)
        tool.arguments = arguments
        tool.standardOutput = pipe
        tool.standardError = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        tool.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
