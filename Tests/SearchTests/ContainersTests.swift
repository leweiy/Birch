import AppKit
import WebKit
import XCTest
@testable import Search

/// fork: containers (Containers.swift). Which container each way of making a
/// tab puts it in, that the container survives what rebuilds a tab, and that
/// a session written with one reads back with it.
@MainActor
final class ContainersTests: XCTestCase {
    private var browser: Browser!
    private var client: Container!
    private var other: Container!

    override class func setUp() {
        setenv("SEARCH_PROBE", "containers-\(getpid())", 1)
        super.setUp()
    }

    /// The test world's folder and settings go with it: its session files
    /// would otherwise come back as tabs in the next class's browsers.
    override class func tearDown() {
        if let world = Store.world, world.hasPrefix("containers-") {
            try? FileManager.default.removeItem(at: Store.folder)
            UserDefaults.standard.removePersistentDomain(forName: Fork.bundleID + ".test.\(world)")
        }
        super.tearDown()
    }

    override func setUp() {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        client = Containers.shared.add(named: "Client A", colour: 1)
        other = Containers.shared.add(named: "Client B", colour: 2)
    }

    override func tearDown() {
        browser.closeAll()
        browser = nil
        for container in Containers.shared.list { Containers.shared.delete(container.id) }
    }

    private let page = URL(string: "https://app.example/till")!

    /// A tab in front, in `container`, the way Open Link in Container makes one.
    private func front(in container: UUID?) -> Tab {
        browser.open(page, foreground: true, container: .some(container))
    }

    func testStoresAreMadeOnceAndKnowTheirContainer() {
        let store = Containers.store(for: client.id)
        XCTAssertTrue(store === Containers.store(for: client.id), "one store per container, so tabs share processes")
        XCTAssertFalse(store === Containers.store(for: other.id))
        XCTAssertEqual(Containers.id(of: store), client.id)
        XCTAssertNil(Containers.id(of: Spaces.store(for: browser.spaceID)), "a space's store is no container")
        XCTAssertTrue(Spaces.everyStore.contains { $0 === store }, "privacy and Clear Browsing Data reach it")
    }

    func testCommandTInheritsTheActiveTabsContainer() {
        _ = front(in: client.id)
        browser.newTab()
        XCTAssertEqual(browser.active?.containerID, client.id)

        _ = front(in: nil)
        browser.newTab()
        XCTAssertNil(browser.active?.containerID, "⌘T from a normal tab opens with none")
    }

    func testCommandTReusesOnlyABlankInTheSameContainer() {
        _ = front(in: nil)
        browser.newTab()
        let plainBlank = browser.active
        _ = front(in: client.id)
        browser.newTab()
        XCTAssertFalse(browser.active === plainBlank, "a blank with no container isn't reused for a client's ⌘T")
        XCTAssertEqual(browser.active?.containerID, client.id)
    }

    func testLinksDuplicatesAndSplitsKeepTheSourceContainer() {
        let source = front(in: client.id)
        let link = browser.open(URL(string: "https://app.example/report")!, foreground: false, from: source, link: true)
        XCTAssertEqual(link.containerID, client.id, "Open Link in New Tab")

        browser.select(source)
        browser.duplicate()
        XCTAssertEqual(browser.active?.containerID, client.id, "Duplicate Tab")

        browser.select(source)
        browser.prefs.splitView = true
        browser.startSplit()
        XCTAssertEqual(browser.active?.containerID, client.id, "Split View pane")
    }

    func testLinkMenuPicksAnotherContainer() {
        let source = front(in: client.id)
        browser.open(page, inContainer: other.id, from: source)
        XCTAssertTrue(browser.tabs.contains { $0.containerID == other.id })
        browser.open(page, inContainer: nil, from: source)
        XCTAssertTrue(browser.tabs.contains { $0 !== source && $0.containerID == nil && $0.address == page })
    }

    func testPrivateTabsNeverHaveOne() {
        let shy = Tab(shy: true, configuration: Web.configuration(shy: true, container: client.id))
        XCTAssertNil(shy.containerID)
    }

    func testMovingSpacesKeepsTheContainer() {
        let tab = front(in: client.id)
        tab.rehome(in: UUID())
        XCTAssertEqual(tab.containerID, client.id, "moved to another space, still signed in as the client")
    }

    func testChangingContainerRebuildsAgainstTheNewStore() {
        let tab = front(in: client.id)
        browser.setContainer(tab, to: other.id)
        XCTAssertEqual(tab.containerID, other.id)
        XCTAssertTrue(tab.store === Containers.store(for: other.id))
        XCTAssertEqual(tab.address, page, "same page, reloaded there")
        browser.setContainer(tab, to: nil)
        XCTAssertNil(tab.containerID)
    }

    func testSiteRoutingNeverTakesAClientsLinkOut() {
        let tab = front(in: client.id)
        XCTAssertFalse(browser.sendToSpace(page, from: tab))
    }

    func testSessionRoundTrip() throws {
        let tab = front(in: client.id)
        _ = front(in: nil)
        let shape = browser.session(browser.tabs, active: tab.id)
        let written = try XCTUnwrap(shape.tabs.first { $0.containerID != nil })
        XCTAssertEqual(written.containerID, client.id)

        let read = try JSONDecoder().decode(Session.Shape.self, from: JSONEncoder().encode(shape))
        XCTAssertEqual(read.tabs.map(\.containerID), shape.tabs.map(\.containerID))

        // An older file, and one naming a container deleted since.
        let old = try JSONDecoder().decode(Session.Entry.self, from: Data(#"{"url":"https://a.example","title":"A"}"#.utf8))
        XCTAssertNil(old.containerID)
        XCTAssertNil(Containers.known(UUID()), "a deleted container's tab restores with none")
        XCTAssertEqual(Containers.known(client.id), client.id)
    }

    func testSleepAndWakeKeepTheContainer() {
        let tab = front(in: client.id)
        _ = tab.web
        tab.sleep(picture: nil)
        XCTAssertTrue(tab.asleep)
        XCTAssertEqual(tab.containerID, client.id)
        tab.wake()
        XCTAssertEqual(tab.containerID, client.id)
    }

    func testDeletingClosesItsTabsAndANewOneStartsAfresh() {
        _ = front(in: client.id)
        _ = front(in: nil)
        let old = client.id
        Containers.shared.delete(old)
        XCTAssertFalse(browser.tabs.contains { $0.containerID == old })
        XCTAssertNil(Containers.known(old))
        let again = Containers.shared.add(named: "Client A")
        XCTAssertNotEqual(again.id, old, "same name, new id, new store: signed out")
    }

    // MARK: - ⌘E's picker

    func testPickerRowsMatchByTyping() {
        let temp = Container(id: UUID(), name: "Temp", colour: 1)
        let tempest = Container(id: UUID(), name: "Tempest", colour: 2)
        let attempt = Container(id: UUID(), name: "Attempt", colour: 3)
        let list = [attempt, tempest, temp]
        typealias Pick = ContainerPicker.Pick

        XCTAssertEqual(ContainerPicker.rows(for: "", in: list), [Pick.none] + list.map { .existing($0.id) })
        XCTAssertEqual(ContainerPicker.rows(for: "  temp ", in: list),
                       [.existing(tempest.id), .existing(temp.id), .existing(attempt.id)],
                       "starts-with first, then contains; an exact name offers no Create")
        XCTAssertEqual(ContainerPicker.rows(for: "temp", in: list).first, .existing(tempest.id))
        XCTAssertEqual(ContainerPicker.rows(for: "Acme", in: list), [.create("Acme")], "no match: Create is first, so Return makes it")
        XCTAssertEqual(ContainerPicker.rows(for: "Tem", in: [temp]), [.existing(temp.id), .create("Tem")], "a match comes before Create")
        XCTAssertEqual(ContainerPicker.rows(for: "TEMP", in: [temp]), [.existing(temp.id)], "case aside")
        XCTAssertEqual(ContainerPicker.rows(for: "no", in: []), [.none, .create("no")])
        XCTAssertEqual(ContainerPicker.rows(for: "none", in: []), [.none])
    }

    func testPickerOpensANewTabWhereChosen() {
        _ = front(in: client.id)
        let picker = ContainerPicker.shared

        picker.toggle(in: browser)
        XCTAssertTrue(picker.showing(in: browser))
        picker.choose(.existing(other.id))
        XCTAssertFalse(picker.showing(in: browser))
        XCTAssertEqual(browser.active?.containerID, other.id)
        XCTAssertTrue(browser.active?.isBlank == true)

        picker.toggle(in: browser)
        picker.choose(.none)
        XCTAssertNil(browser.active?.containerID, "No container, even from a client's tab")

        picker.toggle(in: browser)
        picker.typed = "Acme"
        picker.chooseSelected()
        let made = Containers.shared.list.first { $0.name == "Acme" }
        XCTAssertNotNil(made, "typed and Return: made on the fly")
        XCTAssertEqual(browser.active?.containerID, made?.id)

        picker.toggle(in: browser)
        picker.toggle(in: browser)
        XCTAssertFalse(picker.showing(in: browser), "⌘E again puts it away")
    }
}
