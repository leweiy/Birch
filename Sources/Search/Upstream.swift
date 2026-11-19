import Foundation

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
    nonisolated static let version = "1.0.15"
}
