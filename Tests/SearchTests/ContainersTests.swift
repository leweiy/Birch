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
        Store.settings.set(["app.example"], forKey: "containers.sites")
        browser = Browser(record: WindowRecord())
        client = Containers.shared.add(named: "Client A", colour: 1)
        other = Containers.shared.add(named: "Client B", colour: 2)
    }

    override func tearDown() {
        Store.settings.removeObject(forKey: "containers.sites")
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

    func testBlankNewTabPicksTheStoreWhenYouSubmitAnAddress() throws {
        for destination in ["https://docs.example/", "https://app.example/report"] {
            _ = front(in: client.id)
            browser.newTab()
            XCTAssertNil(browser.active?.containerID)
            browser.typed = destination
            browser.submit()
            let tab = try XCTUnwrap(browser.active)
            let store = destination.contains("app")
                ? Containers.store(for: client.id) : Spaces.store(for: browser.spaceID)
            XCTAssertTrue(tab.web.configuration.websiteDataStore === store)
        }
    }

    func testReusingABlankTabClearsThePreviousContainerCandidate() {
        _ = front(in: client.id)
        browser.newTab()
        let blank = browser.active
        _ = front(in: nil)
        browser.newTab()
        XCTAssertTrue(browser.active === blank)
        browser.active?.go(to: page)
        XCTAssertNil(browser.active?.containerID)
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
        browser.active?.go(to: page)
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

    func testClosingItsLastTabDeletesTheContainer() async {
        let first = front(in: client.id)
        let second = front(in: client.id)
        _ = front(in: nil)
        browser.close(first)
        await Task.yield()
        XCTAssertNotNil(Containers.known(client.id), "a tab still open in it")
        browser.close(second)
        let gone = expectation(description: "dropped")
        DispatchQueue.main.async { gone.fulfill() }
        await fulfillment(of: [gone])
        XCTAssertNil(Containers.known(client.id), "its last tab closed, it goes")
        XCTAssertNotNil(Containers.known(other.id), "one never opened stays until a tab of its closes")
    }

    func testNewTabInAGroupJoinsIt() {
        let grouped = browser.prefs.usesTabGroups
        defer { browser.prefs.usesTabGroups = grouped }
        browser.prefs.usesTabGroups = true
        let tab = front(in: nil)
        let group = browser.addTabGroup(containing: tab)
        browser.select(tab)
        browser.newTab()
        XCTAssertEqual(browser.active.flatMap { browser.group(of: $0) }, group)
        XCTAssertNotEqual(browser.activeID, tab.id)
    }

    func testPlusButtonOpensOutsideTheGroup() {
        let grouped = browser.prefs.usesTabGroups
        defer { browser.prefs.usesTabGroups = grouped }
        browser.prefs.usesTabGroups = true
        let tab = front(in: nil)
        _ = browser.addTabGroup(containing: tab)
        browser.select(tab)
        browser.newTab(container: nil, loose: true)
        XCTAssertNotEqual(browser.activeID, tab.id)
        XCTAssertNil(browser.active.flatMap { browser.group(of: $0) }, "the + button's tab is in no group")
    }

    func testTogglesTurnOffAutoDeleteAndGroupJoining() async {
        let prefs = browser.prefs
        let saved = (prefs.deletesEmptyContainers, prefs.newTabJoinsGroup, prefs.usesTabGroups)
        defer { (prefs.deletesEmptyContainers, prefs.newTabJoinsGroup, prefs.usesTabGroups) = saved }
        prefs.deletesEmptyContainers = false
        prefs.newTabJoinsGroup = false
        prefs.usesTabGroups = true

        let tab = front(in: client.id)
        _ = front(in: nil)
        browser.close(tab)
        let settled = expectation(description: "settled")
        DispatchQueue.main.async { settled.fulfill() }
        await fulfillment(of: [settled])
        XCTAssertNotNil(Containers.known(client.id), "kept with auto-delete off")

        let grouped = front(in: nil)
        _ = browser.addTabGroup(containing: grouped)
        browser.select(grouped)
        browser.newTab()
        XCTAssertNil(browser.active.flatMap { browser.group(of: $0) }, "⌘T stays out of the group when off")
    }

    func testWhiteAndYellowAreContainerColours() {
        XCTAssertEqual(Array(Container.colourNames.suffix(2)), ["White", "Yellow"])
        XCTAssertEqual(Container.colours.count, Container.colourNames.count)
        XCTAssertEqual(Spaces.colourNames.count, 6, "a space's palette is upstream's")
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
    func testEmptyAllowListStopsAutomaticInheritanceButNotExplicitChoices() {
        Store.settings.removeObject(forKey: "containers.sites")
        let source = front(in: client.id)
        browser.newTab()
        XCTAssertNil(browser.active?.containerID)
        XCTAssertNil(browser.open(page, foreground: false, from: source).containerID)
        browser.select(source)
        browser.duplicate()
        XCTAssertNil(browser.active?.containerID)
        browser.select(source)
        browser.prefs.splitView = true
        browser.startSplit()
        XCTAssertNil(browser.active?.containerID)
        browser.newTab(container: .some(client.id))
        XCTAssertEqual(browser.active?.containerID, client.id)
        XCTAssertEqual(browser.open(page, foreground: false, from: source, container: .some(other.id)).containerID, other.id)
    }

    func testAllowListMatchesTheDestinationAndItsSubdomains() {
        let source = front(in: client.id)
        for text in ["https://app.example/x", "https://shop.app.example/x"] {
            XCTAssertEqual(browser.open(URL(string: text)!, foreground: false, from: source).containerID, client.id)
        }
        for text in ["https://google.com", "https://notapp.example", "https://app.example.evil.com"] {
            XCTAssertNil(browser.open(URL(string: text)!, foreground: false, from: source).containerID)
        }
        let outside = browser.open(URL(string: "https://google.com")!, foreground: true, container: .some(client.id))
        browser.select(outside)
        browser.prefs.splitView = true
        browser.startSplit()
        browser.active?.go(to: page)
        XCTAssertEqual(browser.active?.containerID, client.id)
    }

    func testSharedSiteListNormalizesAndRemovesDomains() {
        Containers.shared.addSite(" https://WWW.App.example/path ")
        XCTAssertEqual(Containers.shared.sites, ["app.example"], "duplicates are normalized")
        Containers.shared.addSite("*.accounts.example")
        Containers.shared.addSite("not a domain")
        XCTAssertEqual(Containers.shared.sites, ["app.example", "accounts.example"])
        Containers.shared.removeSite("app.example")
        XCTAssertEqual(Containers.shared.sites, ["accounts.example"])
    }

    func testLooseNewTabChecksDestination() {
        let source = front(in: client.id)
        let typed = URL(string: "https://google.com")!
        XCTAssertNil(browser.open(typed, foreground: false, from: source, loose: true).containerID)
        let outside = browser.open(typed, foreground: true, container: .some(client.id))
        XCTAssertEqual(browser.open(page, foreground: false, from: outside, loose: true).containerID, client.id)
    }

    func testWebKitLinkLeavesContainerButScriptPopupKeepsIt() async throws {
        let source = front(in: client.id)
        source.web.stopLoading()
        source.web.loadHTMLString("<a id='link' href='https://outside.example/' target='_blank'>Outside</a><form id='form' action='https://forms.example/' target='_blank'><input name='query' value='report'></form>", baseURL: page)
        for _ in 0..<200 {
            if !source.web.isLoading { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        source.popupGesture.record(origin: nil, kind: "input")
        _ = try await source.web.evaluateJavaScript("document.getElementById('link').click(); true")
        for _ in 0..<200 {
            if browser.tabs.contains(where: { $0 !== source && $0.address?.host == "outside.example" }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let link = try XCTUnwrap(browser.tabs.first { $0 !== source && $0.address?.host == "outside.example" })
        XCTAssertNil(link.containerID, "WebKit must not load an off-list link into the opener's store")
        source.popupGesture.record(origin: nil, kind: "input")
        _ = try await source.web.evaluateJavaScript("window.open('https://accounts.example/', '_blank'); true")
        for _ in 0..<200 {
            if browser.tabs.contains(where: { $0.address?.host == "accounts.example" }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let popup = try XCTUnwrap(browser.tabs.first { $0.address?.host == "accounts.example" })
        XCTAssertEqual(popup.containerID, client.id, "a script popup keeps its opener for SSO")
        source.popupGesture.record(origin: nil, kind: "input")
        _ = try await source.web.evaluateJavaScript("document.getElementById('form').requestSubmit(); true")
        for _ in 0..<200 {
            if browser.tabs.contains(where: { $0.address?.host == "forms.example" }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let form = try XCTUnwrap(browser.tabs.first { $0.address?.host == "forms.example" })
        XCTAssertNil(form.containerID, "ordinary form targets follow the destination allow list")
        XCTAssertEqual(form.address?.query, "query=report")

    }

    func testOffListBackgroundLinkUsesItsParkedSourcesSpace() throws {
        let source = front(in: client.id)
        let origin = UUID()
        browser.parked[origin] = Parked(tabs: [source], active: source.id)
        let tab = try XCTUnwrap(browser.openOutsideContainer(URLRequest(url: URL(string: "https://outside.example")!),
                                                           from: source, in: origin, configuration: Web.configuration(container: client.id), foreground: false, beside: false))
        XCTAssertTrue(tab.store === Spaces.store(for: origin))
        XCTAssertTrue(browser.parked[origin]?.tabs.contains { $0 === tab } == true)
        XCTAssertFalse(browser.tabs.contains { $0 === tab })
        XCTAssertNotEqual(browser.spaceID, origin, "a background link must not switch the visible space")
        XCTAssertTrue(browser.readRow(origin).tabs.contains { $0.url == "https://outside.example" },
                      "a background link must survive quitting before its space is visited")
    }

    func testOffListPopupPreservesSandbox() async throws {
        let server = try LocalPageServer([
            "/target": .init(type: "text/html", body: "<title>Restricted</title><script>document.title='Scripts ran'</script>")
        ])
        defer { server.stop() }
        let source = front(in: client.id)
        source.web.stopLoading()
        source.web.loadHTMLString("<iframe sandbox='allow-popups allow-same-origin' srcdoc=\"<a id='link' href='\(server.url("/target").absoluteString)' target='_blank'>Open</a>\"></iframe>", baseURL: page)
        for _ in 0..<200 {
            if !source.web.isLoading { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        source.popupGesture.record(origin: "https://app.example:0", kind: "input")
        _ = try await source.web.evaluateJavaScript("document.querySelector('iframe').contentDocument.getElementById('link').click(); true")
        for _ in 0..<200 {
            if let tab = browser.tabs.first(where: { $0 !== source && $0.address == server.url("/target") }),
               !tab.web.isLoading { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let target = try XCTUnwrap(browser.tabs.first { $0 !== source && $0.address == server.url("/target") })
        XCTAssertNil(target.containerID)
        XCTAssertTrue(target.web.configuration.websiteDataStore === Spaces.store(for: browser.spaceID))
        XCTAssertEqual(target.web.title, "Restricted", "rerouting must preserve inherited script restrictions")
        XCTAssertTrue(Containers.usesStore(Spaces.store(for: browser.spaceID), in: target.web))
        XCTAssertFalse(Containers.usesStore(Containers.store(for: client.id), in: target.web))
    }

}
