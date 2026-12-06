import Foundation

// A plain test runner for the Swift that doesn't need a Mac or an iPhone to run: the line between the phone and the
// Mac Pro (Shared/), the Mac Pro's key names and its reading of its own network. No XCTest and no package: the same
// files compile with nothing but the Swift compiler, on the Mac Studio and on Linux alike (Tests/run.sh).
// Each test file adds its tests in a function that main.swift calls.

var failed = 0
var passed = 0
private var current = ""

/// One thing that must be true. A failure is printed with where it was and counted; the test goes on.
func check(_ ok: Bool, _ what: @autoclosure () -> String = "", file: String = #file, line: Int = #line) {
    if ok { passed += 1; return }
    failed += 1
    print("  FAILED in \"\(current)\": \(what()) (\(URL(fileURLWithPath: file).lastPathComponent):\(line))")
}

func equal<T: Equatable>(_ got: T, _ want: T, _ what: String = "", file: String = #file, line: Int = #line) {
    check(got == want, "\(what) got \(got), wanted \(want)", file: file, line: line)
}

/// Runs [body] as the test called [name]. With an argument on the command line, only tests whose name contains it.
func test(_ name: String, _ body: () -> Void) {
    if let only = CommandLine.arguments.dropFirst().first, !name.contains(only) { return }
    current = name
    let before = failed
    let start = Date()
    body()
    print("\(failed == before ? "ok  " : "FAIL") \(name) (\(Int(Date().timeIntervalSince(start) * 1000)) ms)")
}

/// Bytes from hex ("0a ff" or "0aff").
func hex(_ text: String) -> [UInt8] {
    let digits = Array(text.filter { !$0.isWhitespace })
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}

func hex(_ bytes: [UInt8]) -> String { return bytes.map { String(format: "%02x", $0) }.joined() }

/// Waits, a hundredth of a second at a time and [seconds] at most, until [done] says so; whether it did.
func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return done()
}

/// Something several threads may read and change (what a test's callbacks collect).
final class Box<T> {
    private var held: T
    private let lock = NSLock()
    init(_ value: T) { held = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
    func change(_ how: (inout T) -> Void) { lock.lock(); how(&held); lock.unlock() }
}
