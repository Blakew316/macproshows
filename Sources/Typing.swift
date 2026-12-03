import AppKit

/// A text box with the focus on this Mac, as the phone's keyboard fills it (as an Apple TV's text boxes bring the
/// iPhone's keyboard up): this app's own (its search), or, with Accessibility allowed to the helper, another app's.
enum Typing {
    /// What the phone shows: the box's name and what's in it; nil when nothing is being typed into.
    static func current() -> [String: Any]? {
        if NSApp.isActive, let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isFieldEditor,
           let f = tv.delegate as? NSTextField {
            return ["label": f.placeholderString ?? "", "text": tv.string, "secure": f is NSSecureTextField]
        }
        return ControlLink.seen.box.map { ["label": $0.label, "text": $0.text, "secure": $0.secure] }
    }

    /// The box's text becomes [text].
    static func set(_ text: String) {
        if NSApp.isActive, let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isFieldEditor {
            tv.string = text
            tv.didChangeText()
            return
        }
        ControlLink.fill(text)
    }
}

/// This Mac's sound, as its volume keys set it.
enum Volume {
    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err)
    }
    /// nil volume: the sound goes where macOS can't set it (it answers "missing value").
    static func read() -> (Int?, Bool) {
        let d = run("output volume of (get volume settings)")
        let v: Int? = (d == nil || d?.descriptorType == FourCharCode(0x7479_7065) || d?.descriptorType == FourCharCode(0x6d73_6e67)) ? nil : Int(d!.int32Value)
        let m = run("output muted of (get volume settings)")?.booleanValue ?? false
        return (v, m)
    }
    static func change(_ by: Int) {
        _ = run("set volume output volume ((output volume of (get volume settings)) + \(by))")
        if by > 0 { _ = run("set volume without output muted") }
    }
    static func set(_ to: Int) { _ = run("set volume output volume \(max(0, min(100, to)))") }
    static func toggleMute() { _ = run("set volume output muted (not (output muted of (get volume settings)))") }
}
