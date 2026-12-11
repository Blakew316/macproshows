import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var main: MainWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        // A copy opened anywhere but Applications goes there and that one is opened: nothing below happens in it.
        Home.settle()
        buildMenu()
        let m = MainWindow()
        main = m
        m.showWindow(nil)
        m.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Films come from Drive through this Mac's own line to it, in pieces (DriveDoor), each with the sign-in
        // that's good at that moment.
        DriveDoor.shared.source = { Drive.mediaURL($0) }
        DriveDoor.shared.signIn = { Google.forPiece(again: $0) }
        DriveDoor.shared.signedIn = { Google.signedIn }
        // (After those: the check points the line at a public file of Google's, with nobody's sign-in.)
        if Check.on { Check.run(m) }
        Updater.busy = { [weak m] in m?.playing ?? false }
        Updater.start()
        Remote.start(m)
        // What this Mac is (its graphics card, what it decodes) is asked a minute in, after the updater's first
        // look: whatever asking did to the app on some Mac, a newer build would still get in first.
        if !Check.on { DispatchQueue.main.asyncAfter(deadline: .now() + 60) { Picture.settle() } }
        // This build came up here: the update that brought it puts the one before back when this isn't written.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Home.cameUp() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return true }

    @objc private func refresh() { main?.refresh() }
    /// A film above 1080p plays on this Mac itself when it can; this sends the one that's open to the Mac Studio's
    /// converter instead, or brings it back (PlayerWindow.switchWay). Kept for that film.
    @objc private func throughStudio() { main?.playerWindow?.switchWay() }
    @objc private func signOut() {
        Google.signOut()
        main?.start()
    }

    private func buildMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Refresh Library", action: #selector(refresh), keyEquivalent: "r").target = self
        app.addItem(withTitle: "Sign Out of Google", action: #selector(signOut), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Woodruff Watch", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Woodruff Watch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        let viewItem = NSMenuItem()
        bar.addItem(viewItem)
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f").keyEquivalentModifierMask = [.command, .control]
        view.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        view.addItem(.separator())
        view.addItem(withTitle: "Play Through the Mac Studio", action: #selector(throughStudio), keyEquivalent: "").target = self
        viewItem.submenu = view
        NSApp.mainMenu = bar
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// "Play Through the Mac Studio" is there to pick while a film above 1080p is open, ticked while that film
    /// comes from the Mac Studio.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(throughStudio) else { return true }
        let film = main?.playerWindow
        item.state = film?.eitherWay == true && film?.throughStudio == true ? .on : .off
        return film?.eitherWay == true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
