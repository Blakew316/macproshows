import Foundation

// The Mac Pro's screens, where it needs no Mac to work out (Sources/Screens.swift): what's said of a screen to the
// phone, which other mode a screen is set to for a moment to have its picture sent afresh, and when looking for
// screens again has found one.

private func screen(_ vendor: UInt32, id: UInt32 = 1, wide: Int = 1920, high: Int = 1080, hertz: Double = 60) -> Screen {
    return Screen(id: id, vendor: vendor, model: 7, wide: wide, high: high, hertz: hertz)
}

private func mode(_ wide: Int, _ high: Int, _ hertz: Double, dots: Int? = nil, usable: Bool = true, interlaced: Bool = false) -> ScreenMode {
    return ScreenMode(wide: wide, high: high, dots: dots ?? wide, hertz: hertz, usable: usable, interlaced: interlaced)
}

/// Sony's and Apple's makers' numbers, and what macOS gives a screen that didn't say who made it ('unkn').
private let sony: UInt32 = 0x4DD9, apple: UInt32 = 0x610, unknown: UInt32 = 0x756E6B6E

func screensTests() {
    test("Screens: a screen says who made it, in the maker's three letters") {
        equal(screen(sony).maker, "SNY")
        equal(screen(apple).maker, "APP")
        check(screen(unknown).maker == nil, "one that didn't say has none")
        check(screen(0).maker == nil, "nor has nothing at all")
        check(screen(0x7FFF).maker == nil, "nor what isn't three letters")
        check(screen(0x8000 | sony).maker == nil, "nor a number too big to be a maker's")
    }

    test("Screens: only one that says who made it is a screen to look at") {
        check(screen(sony).real)
        check(!screen(unknown).real, "what macOS draws on with nothing plugged in isn't one")
    }

    test("Screens: the phone is told a screen's maker, its size and how often it's drawn") {
        equal(screen(sony).said, "SNY 1920×1080 60 Hz")
        equal(screen(sony, wide: 3840, high: 2160, hertz: 29.97).said, "SNY 3840×2160 30 Hz")
        equal(screen(sony, hertz: 0).said, "SNY 1920×1080", "a screen that doesn't say how often says nothing of it")
        equal(screen(sony, hertz: .nan).said, "SNY 1920×1080")
        equal(screen(sony, hertz: .infinity).said, "SNY 1920×1080")
        equal(screen(sony, hertz: -60).said, "SNY 1920×1080")
    }

    test("Screens: the phone is told only of the screens there are to look at") {
        equal(Screens.said([screen(unknown), screen(sony, id: 2)]), ["SNY 1920×1080 60 Hz"])
        equal(Screens.said([screen(unknown)]), [])
        equal(Screens.said([]), [])
    }

    test("Screens: the mode to go to is one of the same size, the nearest in how often it's drawn") {
        let now = mode(1920, 1080, 60)
        let modes = [mode(1280, 720, 60), now, mode(1920, 1080, 50), mode(1920, 1080, 59.94), mode(1920, 1080, 30)]
        equal(Screens.other(than: now, among: modes), 3)
        equal(Screens.other(than: mode(1920, 1080, 50), among: modes), 3, "from 50 the nearest is 59.94")
    }

    test("Screens: with none of the same size, the nearest in how many dots across") {
        let now = mode(1920, 1080, 60)
        equal(Screens.other(than: now, among: [mode(800, 600, 60), now, mode(1280, 720, 60), mode(3840, 2160, 30)]), 2)
        // (The same dots drawn at another size is the same picture to the screen: it wouldn't be sent afresh.)
        equal(Screens.other(than: now, among: [now, mode(960, 540, 60, dots: 1920)]), nil)
    }

    test("Screens: a mode that isn't fit to use is never gone to") {
        let now = mode(1920, 1080, 60)
        equal(Screens.other(than: now, among: [now, mode(1920, 1080, 30, interlaced: true), mode(1920, 1080, 50, usable: false)]), nil)
        equal(Screens.other(than: now, among: [now]), nil, "nor is there one with only the mode it's in")
        equal(Screens.other(than: now, among: [now, now]), nil)
        equal(Screens.other(than: now, among: []), nil)
    }

    test("Screens: looking again has found one when what's seen has changed and there's a screen to look at") {
        let tv = screen(sony, id: 5)
        check(Screens.found(before: [], now: [tv]))
        check(Screens.found(before: [screen(unknown)], now: [tv]), "the one macOS drew on meanwhile gave way to it")
        check(!Screens.found(before: [tv], now: [tv]), "the same one as before isn't found, it was there")
        check(!Screens.found(before: [tv], now: []), "nor is none")
        check(!Screens.found(before: [], now: [screen(unknown)]), "nor one nobody could look at")
    }

    test("Screens: the phone's button waits out all that the Mac Pro does") {
        let longest = Screens.lit + Screens.settle + Screens.wait + Screens.hold
        check(DisplayWake.looking >= longest + 2, "and the screen's own moment to show the picture")
        // (IOKit heeds a call to look again once in ten seconds: a tap sooner than that would ask nothing.)
        check(DisplayWake.looking >= 10, "and macOS's own pause between two looks")
    }
}
