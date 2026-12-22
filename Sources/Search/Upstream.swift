import AppKit

// fork: Birch is Search 1.0.15 with containers, under a name of its own so it
// never shares a data folder, settings, website data, keychain items or an
// update channel with an installed Search.

/// Who this copy is. Not `App`, which is SwiftUI's protocol `SearchApp`
/// conforms to: an `App` of our own would shadow it module-wide.
enum Fork {
    /// Must match CFBundleIdentifier in build.sh. Everything keyed by the
    /// bundle id (defaults, WebKit's default store) follows it on its own;
    /// keychain services, log subsystems and labels are named from this.
    nonisolated static let bundleID = "com.zach.birch"
    /// Also the data folder's name: renaming means moving that folder by hand.
    nonisolated static let name = "Birch"
}

/// The upstream release this fork is based on. Kept in step with the UPSTREAM
/// file at the repo root: merging upstream means bumping both together.
enum Upstream {
    nonisolated static let version = "1.0.30"

    /// The upstream app, when it is installed beside Birch.
    nonisolated static let bundleID = "com.officecommun.search"

    @MainActor static var installed: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    /// A tab's right-click › Send to Search: the page opens in Search behind
    /// whatever is in front, so Search's Sync with iCloud carries it to the
    /// iPhone app, which Birch can't reach (its CloudKit container is
    /// Search's team's).
    @MainActor static func send(_ url: URL) {
        guard let app = installed else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }

    /// What View Upstream Changelog opens.
    nonisolated static let changelog = URL(string: "https://searchbrowser.app/changelog")!

    /// Whether a feed's version is newer than the base, number by number:
    /// 1.0.16 and 1.1 are, 1.0.15 and 1.0.9 aren't. Not the feed's build
    /// number, which Updater compared: builds are build.sh's timestamps, so
    /// every Birch build would look newer than any release.
    nonisolated static func isNewer(_ found: String, than base: String = Upstream.version) -> Bool {
        func parts(_ text: String) -> [Int] {
            text.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        var a = parts(found), b = parts(base)
        let count = max(a.count, b.count)
        a += Array(repeating: 0, count: count - a.count)
        b += Array(repeating: 0, count: count - b.count)
        return a.lexicographicallyPrecedes(b) ? false : a != b
    }

    /// The changelog, in a tab of the window in front.
    @MainActor static func openChangelog() {
        guard let browser = Browsers.front else { return }
        browser.open(changelog, foreground: true)
        Browsers.show(browser)
    }
}
