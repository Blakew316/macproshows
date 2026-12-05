import Foundation
import CoreGraphics

// Runs the Mac Pro's screen code for real, on whatever Mac this is (Tests/mac/run.sh builds it): what macOS and
// IOKit are asked there (Sources/Display.swift) can't be checked anywhere but on a Mac. It looks at the screens,
// goes through the whole of Display.show, then sends every screen its picture afresh and checks that each is left
// as it was found. A Mac with no screen, or none with another mode to go to, has less to go through: that's said,
// and isn't a failure.

setvbuf(stdout, nil, _IOLBF, 0)

/// [screens] as this run prints them: "SNY 1920×1080 60 Hz", or "none".
func words(_ screens: [Screen]) -> String {
    return screens.isEmpty ? "none" : screens.map { $0.said }.joined(separator: ", ")
}

/// Ends the run once the screens are as they were found, or after [tries] looks half a second apart.
func settle(_ first: [Screen], tries: Int) {
    let now = Display.seen()
    if now == first { print("left as found: \(words(now))"); print("passed"); exit(0) }
    if tries <= 0 { print("FAILED: the screens weren't left as they were found: \(words(now))"); exit(1) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settle(first, tries: tries - 1) }
}

let first = Display.seen()
print("sees: \(words(first))")
// (Whatever goes wrong, this doesn't wait for ever: not even with the main thread held up in macOS.)
DispatchQueue.global().asyncAfter(deadline: .now() + 90) { print("FAILED: still going after a minute and a half"); exit(1) }
Display.show(note: { print($0) }) {
    let sent = Display.resend(Display.seen().map { $0.id }, hold: 2) {
        print("every screen was set to another mode, and set back")
        settle(first, tries: 30)
    }
    if !sent {
        print("no screen here has another mode to go to: nothing more to run")
        settle(first, tries: 30)
    }
}
dispatchMain()
