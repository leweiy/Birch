import AppKit
import XCTest
@testable import Search

/// fork: ⌘W on an empty new tab closes it and goes back to the tab you were
/// on, even when every other tab is in a group. Upstream kept the empty tab
/// there, so ⌘W did nothing.
@MainActor
final class BlankCloseTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        setenv("SEARCH_PROBE", "blank-close-\(getpid())", 1)
        super.setUp()
    }

    /// The test world's folder and settings go with it: its session files
    /// would otherwise come back as tabs in the next class's browsers.
    override class func tearDown() {
        if let world = Store.world, world.hasPrefix("blank-close-") {
            try? FileManager.default.removeItem(at: Store.folder)
            UserDefaults.standard.removePersistentDomain(forName: Fork.bundleID + ".test.\(world)")
        }
        super.tearDown()
    }

    override func setUp() {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        browser.prefs.usesTabGroups = true
    }

    override func tearDown() {
        browser.closeAll()
        browser.tabGroups = []
        browser = nil
    }

    func testAnEmptyTabBesideGroupedTabsClosesBackToTheOneBefore() throws {
        let client = TabGroup(id: UUID(), name: "Client", collapsed: false)
        browser.tabGroups = [client]
        let first = browser.open(URL(string: "https://app.example/a")!, foreground: true)
        let second = browser.open(URL(string: "https://app.example/b")!, foreground: true)
        first.groupID = client.id
        second.groupID = client.id
        // Loose tabs that aren't these two go, so only the grouped ones are left.
        for tab in browser.tabs where tab.groupID == nil { browser.close(tab) }
        browser.select(first)
        browser.newTab()
        let blank = try XCTUnwrap(browser.active)
        XCTAssertTrue(blank.isBlank)

        browser.closeFront()
        XCTAssertFalse(browser.tabs.contains { $0 === blank }, "the empty tab closes")
        XCTAssertEqual(browser.activeID, first.id, "back to the tab you were on")
    }
}
