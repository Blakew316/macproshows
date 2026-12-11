import Foundation

/// Where the app lives on this Mac and which build it keeps, worked out with nothing of a Mac's own: what a copy
/// opened somewhere else does (`Home`), which builds are taken as updates, and the small program that puts a build
/// in place once the app has quit (`Updater`). Tests/SettleTests.swift runs them.
///
/// Twice a Mac Pro was left with an app that couldn't open and nothing to fetch a better one: build 80 died before
/// it started (9 December 2026), and the build sent to mend it was opened from where it was unzipped, so the dead
/// one stayed in Applications and was what opened after the next restart (11 December). So a new build has to say
/// it came up, or the one before it is put back; and a copy opened anywhere puts itself in Applications.
enum Settle {
    /// What a copy of the app does about the app's place as it opens.
    enum Move: Equatable {
        /// It runs where it is.
        case stay
        /// The one in the app's place is opened, and this copy quits.
        case open
        /// This copy goes into the app's place, and that one is opened.
        case install
    }

    /// For a copy of build [build] opened at [here], when the app's place is [place] and holds build [there] (nil:
    /// nothing a build can be read from). [opened] is the last build that came up on this Mac. The copy in the
    /// place is left alone only when it's this build or a newer one and has come up here: one that never has
    /// (it may be unable to) is replaced by this one, which is running.
    /// [stay]: told to stay where it is; [dev]: the build folder's own app on the Mac that builds it.
    static func move(here: String, place: String, build: Int, there: Int?, opened: Int?, stay: Bool, dev: Bool,
                     writable: Bool) -> Move {
        if stay || dev || here == place || !writable { return .stay }
        if let there = there, there >= build, opened == there { return .open }
        return .install
    }

    /// Whether build [build], on offer to a Mac running [current], is taken: a newer one, and not the one that
    /// didn't come up here ([failed]). That one is waited out until a newer build is on offer.
    static func takes(_ build: Int, current: Int, failed: Int?) -> Bool {
        return build > current && build != failed
    }

    /// The build number written in a mark file ("100"), or nil.
    static func number(_ text: String?) -> Int? {
        return text.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// [s] as one word for /bin/sh.
    static func q(_ s: String) -> String { return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// For /bin/sh, run apart from the app: once the app ([pid]) has quit, the build in [target] is kept in [kept],
    /// build [build] is copied from [new] over [target] (the folder itself stays, so the Dock keeps its icon) and
    /// opened. It then has [wait] seconds to write its number in [mark] (the app does as it comes up). If it
    /// doesn't, it is closed, the kept build is put back, and [build] is written in [failed]. A build is put in
    /// only once the one before it is kept, and however it goes the app in [target] is opened at the end.
    /// (Every file is copied, `-I`: left to itself rsync passes over one whose size and time are the same, and a
    /// build number is such a file.)
    static func update(pid: Int32, new: String, target: String, kept: String, mark: String, failed: String,
                       build: Int, wait: Int) -> String {
        return """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf \(q(kept))
        mkdir -p \(q(kept))
        if /usr/bin/rsync -aI --delete \(q(target + "/")) \(q(kept + "/")) && [ -d \(q(kept + "/Contents")) ]; then
          rm -f \(q(mark))
          if /usr/bin/rsync -aI --delete \(q(new + "/")) \(q(target + "/")); then
            xattr -dr com.apple.quarantine \(q(target)) 2>/dev/null
            open \(q(target))
            n=0
            while [ $n -lt \(wait) ]; do
              if [ "$(cat \(q(mark)) 2>/dev/null)" = "\(build)" ]; then exit 0; fi
              sleep 1
              n=$((n + 1))
            done
            pkill -x Shows 2>/dev/null
            sleep 1
          fi
          /usr/bin/rsync -aI --delete \(q(kept + "/")) \(q(target + "/"))
        fi
        echo \(build) > \(q(failed))
        open \(q(target))
        """
    }
}
