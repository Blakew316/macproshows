import AppKit
import IOKit

/// The Mac's screens, as macOS and its graphics cards have them: which are there, looking for them again, and
/// sending one its picture afresh. What's worked out of that is in Screens.swift, which needs no Mac.
///
/// A television that's switched off and on again can come back showing nothing, though this Mac is awake: its
/// graphics card didn't notice the television return, or goes on sending a picture the television no longer takes
/// in. Pulling the cable out and putting it back cures either. So does `show`, without the cable: every output is
/// asked to look at what's plugged into it (what Detect Displays in System Preferences does), and if that finds
/// nothing new, a screen that was there all along is set to another of its modes for a moment and back, which
/// starts its picture again. Putting the display out and lighting it does neither, and brought no picture back.
///
/// Everything here is asked on the main thread.
enum Display {
    /// A look for the screens is under way: another isn't started on top of it.
    private static var busy = false

    /// The screens plugged in and on, as macOS has them now.
    static func seen() -> [Screen] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id -> Screen in
            let set = CGDisplayCopyDisplayMode(id)
            return Screen(id: id, vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                          wide: set?.width ?? CGDisplayPixelsWide(id), high: set?.height ?? CGDisplayPixelsHigh(id),
                          hertz: set?.refreshRate ?? 0)
        }
    }

    /// Whether the display is dark (asleep, the Mac itself awake).
    static var dark: Bool {
        return CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    /// Asks every graphics output to look again at what's plugged into it, as Detect Displays does, and says how
    /// many were asked. (macOS heeds this once in ten seconds at most, for all of them together, and an output
    /// whose display is dark doesn't look.)
    @discardableResult static func detect() -> Int {
        var outputs: io_iterator_t = 0
        // (0 is IOKit's own port, as kIOMasterPortDefault was.)
        guard IOServiceGetMatchingServices(0, IOServiceMatching("IOFramebuffer"), &outputs) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(outputs) }
        var asked = 0
        while true {
            let output = IOIteratorNext(outputs)
            guard output != 0 else { break }
            // (1 is IOKit's kIOFBUserRequestProbe: a person asked for this look.)
            if IOServiceRequestProbe(output, 1) == KERN_SUCCESS { asked += 1 }
            IOObjectRelease(output)
        }
        return asked
    }

    /// Sends [screens] their pictures afresh: each is set to another of its modes (Screens.other picks it), and
    /// [hold] seconds later all are set back as they're kept, then [done]. False, with nothing changed and [done]
    /// never called, when none of them has another mode to go to, or macOS won't have it.
    /// The other mode holds only while this app runs: were the app to stop in that moment, macOS itself would
    /// put the kept one back.
    static func resend(_ screens: [CGDirectDisplayID], hold: Double, then done: @escaping () -> Void) -> Bool {
        var setting: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&setting) == .success else { return false }
        var any = false
        for id in screens {
            guard let now = CGDisplayCopyDisplayMode(id) else { continue }
            let modes = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []
            guard let pick = Screens.other(than: read(now), among: modes.map(read)), pick < modes.count,
                  CGConfigureDisplayWithDisplayMode(setting, id, modes[pick], nil) == .success else { continue }
            any = true
        }
        guard any else { CGCancelDisplayConfiguration(setting); return false }
        guard CGCompleteDisplayConfiguration(setting, .forAppOnly) == .success else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
            CGRestorePermanentDisplayConfiguration()
            done()
        }
        return true
    }

    /// One of macOS's modes, as Screens.swift works with them.
    private static func read(_ mode: CGDisplayMode) -> ScreenMode {
        // (0x40 is IOKit's kDisplayModeInterlacedFlag.)
        return ScreenMode(wide: mode.width, high: mode.height, dots: mode.pixelWidth, hertz: mode.refreshRate,
                          usable: mode.isUsableForDesktopGUI(), interlaced: mode.ioFlags & 0x40 != 0)
    }

    /// Brings back the picture of a screen that came back on showing nothing (see above); the display is to be
    /// lit just before. [note] is told what was seen and done, for the log. [done] is called at the end, when
    /// what's seen is worth saying again. Asked again while it's under way, it does nothing more.
    static func show(note: @escaping (String) -> Void, then done: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        let before = seen()
        func uptime() -> Double { return ProcessInfo.processInfo.systemUptime }
        func finish(_ what: String) {
            note("display: \(what); sees \(words(seen()))")
            busy = false
            done()
        }
        // Once the outputs were asked: a screen that turns up ends it. One that was there all along, when the
        // wait is over, is sent its picture afresh.
        func look(since asked: Double) {
            let now = seen()
            if Screens.found(before: before, now: now) { finish("found a screen"); return }
            if uptime() - asked < Screens.wait {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { look(since: asked) }
                return
            }
            let real = now.filter { $0.real }.map { $0.id }
            if real.isEmpty { finish("no screen found"); return }
            let sent = resend(real, hold: Screens.hold) { finish("sent the picture again") }
            if !sent { finish("the screen has no other mode to send the picture in") }
        }
        // First the display is given time to light: see Screens.lit.
        func ask(since started: Double) {
            if dark, uptime() - started < Screens.lit {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ask(since: started) }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Screens.settle) {
                let outputs = detect()
                note("display: asked \(outputs) outputs to look again; saw \(words(before))")
                look(since: uptime())
            }
        }
        ask(since: uptime())
    }

    /// [screens] as the log has them: "SNY 1920×1080 60 Hz", or "none".
    private static func words(_ screens: [Screen]) -> String {
        return screens.isEmpty ? "none" : screens.map { $0.said }.joined(separator: ", ")
    }
}
