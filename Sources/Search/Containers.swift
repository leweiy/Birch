import SwiftUI
import WebKit
import Darwin

// fork: containers. A named, coloured, persistent website data store a tab can
// be put in, so two tabs side by side — in the same space, the same group —
// are signed in as two different people.
//
// A tab's container is its store: Tab.containerID reads it back from the
// store's identifier, so anything that carries a tab's configuration over —
// WebKit's copy for a popup, a tab asleep and woken — carries the container
// with it, and only the places that build a configuration afresh need to be
// told (the `// fork:` hooks in Browser.swift and elsewhere).
//
// Groups stay organisation only, pins keep the space's store, and nothing
// here is synced: containers.json is not in Sync's list, and a container id
// never goes into what Sync writes.

struct Container: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    /// An index into Container.colours: Spaces.colours plus a few of its
    /// own, so saved indices keep their colour. 0 is none and draws no bar.
    var colour: Int

    var tint: Color? {
        colour > 0 && Self.colours.indices.contains(colour) ? Self.colours[colour] : nil
    }

    // fork: white and yellow for containers only; a space's palette is upstream's.
    static let colours: [Color] = Spaces.colours + [
        Color(red: 0.92, green: 0.92, blue: 0.94), // white
        Color(red: 0.95, green: 0.80, blue: 0.15), // yellow
    ]
    static let colourNames = Spaces.colourNames + ["White", "Yellow"]
}

@MainActor
final class Containers: ObservableObject {
    static let shared = Containers()

    @Published private(set) var list: [Container]

    private init() { list = Containers.read() }

    nonisolated static var file: URL { Store.file("containers.json") }

    // MARK: - inheritance

    static let sitesKey = "containers.sites"

    var sites: [String] { Store.settings.stringArray(forKey: Self.sitesKey) ?? [] }

    func addSite(_ typed: String) {
        guard let site = SpaceRoutes.site(typed), !sites.contains(site) else { return }
        objectWillChange.send()
        Store.settings.set(sites + [site], forKey: Self.sitesKey)
    }

    func removeSite(_ site: String) {
        objectWillChange.send()
        Store.settings.set(sites.filter { $0 != site }, forKey: Self.sitesKey)
    }

    /// Explicit choices and restored tabs bypass this check.
    static func inherited(from source: Tab?, going url: URL) -> UUID? {
        inherited(source?.containerID ?? source?.firstLoadContainer, going: url)
    }

    static func inherited(_ candidate: UUID?, going url: URL) -> UUID? {
        guard let id = known(candidate),
              SpaceRoutes.match(url, in: shared.sites.map { SpaceRoute(site: $0, space: id) }) != nil
        else { return nil }
        return id
    }

    /// The public configuration can name a different store from WebKit's page.
    static func usesStore(_ store: WKWebsiteDataStore, in web: WKWebView) -> Bool {
        let selector = NSSelectorFromString("_pageForTesting")
        guard web.responds(to: selector),
              let library = dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_LAZY) else { return false }
        defer { dlclose(library) }
        guard let symbol = dlsym(library, "WKPageGetWebsiteDataStore") else { return false }
        typealias Page = @convention(c) (AnyObject, Selector) -> UnsafeRawPointer?
        typealias PageStore = @convention(c) (UnsafeRawPointer) -> UnsafeRawPointer?
        guard let page = unsafeBitCast(web.method(for: selector), to: Page.self)(web, selector) else { return false }
        return withExtendedLifetime(store) {
            unsafeBitCast(symbol, to: PageStore.self)(page) == UnsafeRawPointer(Unmanaged.passUnretained(store).toOpaque())
        }
    }

    // MARK: - stores

    /// Each container's store, made once: WebKit shares processes between
    /// views that ask for the same store object, as Spaces.store(for:) does.
    private static var stores: [UUID: WKWebsiteDataStore] = [:]

    /// Built exactly as a space's own store is.
    static func store(for id: UUID, space: UUID? = nil) -> WKWebsiteDataStore {
        if let made = stores[id] { return made }
        let made = WKWebsiteDataStore(forIdentifier: id)
        if Store.keepsSignIns { Store.followSignIns(made) } else { Store.followCookies(made) }
        BrowserProxy.shared.attach(made, profile: Spaces.profile(of: space ?? Spaces.current))
        stores[id] = made
        return made
    }

    /// For Spaces.everyStore: what privacy settings and Clear Browsing Data
    /// walk over.
    static var madeStores: [WKWebsiteDataStore] { Array(stores.values) }

    /// The container a store belongs to, if it is one's. Space and profile
    /// stores have identifiers too, so only a listed container's counts.
    static func id(of store: WKWebsiteDataStore) -> UUID? {
        guard store.isPersistent, let id = store.identifier, shared.list.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// `id` if it is still a container: one deleted since a session was
    /// written comes back as no container.
    static func known(_ id: UUID?) -> UUID? {
        guard let id, shared.list.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    static func container(_ id: UUID?) -> Container? {
        guard let id else { return nil }
        return shared.list.first { $0.id == id }
    }

    // MARK: - the list

    @discardableResult
    func add(named name: String, colour: Int? = nil) -> Container {
        // The next colour round the palette, skipping none, so two new ones
        // never look alike until there are more than the palette holds.
        let picked = colour ?? 1 + list.count % (Container.colours.count - 1)
        let made = Container(id: UUID(), name: name, colour: picked)
        list.append(made)
        write()
        return made
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let at = list.firstIndex(where: { $0.id == id }) else { return }
        list[at].name = name
        write()
    }

    func recolour(_ id: UUID, to colour: Int) {
        guard Container.colours.indices.contains(colour), let at = list.firstIndex(where: { $0.id == id }) else { return }
        list[at].colour = colour
        write()
    }

    /// Its tabs closed in every window and space, then its store emptied and
    /// removed the way a deleted space's is — retried at the next launch if
    /// WebKit still holds it (Spaces.sweep). A new container of the same name
    /// is a new id and a new store: signed out.
    func delete(_ id: UUID) {
        guard list.contains(where: { $0.id == id }) else { return }
        for browser in Browsers.all { browser.closeContainer(id) }
        let store = Containers.stores.removeValue(forKey: id)
        list.removeAll { $0.id == id }
        write()
        Spaces.eraseStore(store, id: id)
    }

    /// fork: a container goes once its last tab does, in every window and
    /// parked space, so the list holds only what's in use. Deferred a turn:
    /// close() runs inside delete()'s own closeContainer.
    /// ponytail: profiles with no open window aren't checked; their tabs
    /// come back with no container.
    func dropIfUnused(_ id: UUID?, from caller: Browser) {
        guard let id, caller.prefs.deletesEmptyContainers else { return }
        DispatchQueue.main.async {
            guard self.list.contains(where: { $0.id == id }) else { return }
            let used = (Browsers.all + [caller]).contains { browser in
                browser.tabs.contains { $0.containerID == id }
                    || browser.parked.values.contains { $0.tabs.contains { $0.containerID == id } }
            }
            if !used { self.delete(id) }
        }
    }

    // MARK: - file

    private static func read() -> [Container] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        do {
            return try JSONDecoder().decode([Container].self, from: data)
        } catch {
            Store.quarantine(file)
            return []
        }
    }

    private func write() {
        let snapshot = list
        Disk.write(Containers.file) { try? JSONEncoder().encode(snapshot) }
    }
}

// MARK: - tabs in and out of containers

extension Browser {
    /// Container ▸ …: the tab moves to that container's store (nil: the
    /// space's), signed in as that container is. Its page reloads there.
    func setContainer(_ tab: Tab, to id: UUID?) {
        guard !tab.shy, !tab.bench else { return }
        tab.firstLoadContainer = nil
        guard tab.containerID != Containers.known(id) else { return }
        let left = tab.containerID  // fork:
        defer { Containers.shared.dropIfUnused(left, from: self) }
        tab.objectWillChange.send()
        tab.recontain(Containers.known(id), space: spaceID)
        objectWillChange.send()
        if visibleTabIDs.contains(tab.id) { tab.wake() }
        writeSession(now: true)
    }

    /// Every tab of a container being deleted: closed here and in the spaces
    /// parked behind this window, their rows written without them.
    func closeContainer(_ id: UUID) {
        for tab in tabs where tab.containerID == id { close(tab) }
        for (space, row) in parked {
            let going = row.tabs.filter { $0.containerID == id }
            guard !going.isEmpty else { continue }
            var kept = row
            kept.tabs.removeAll { $0.containerID == id }
            if let active = kept.active, going.contains(where: { $0.id == active }) { kept.active = kept.tabs.first?.id }
            kept.splits = kept.splits.filter { pair in !pair.tabs.contains { id in going.contains { $0.id == id } } }
            parked[space] = kept
            going.forEach { $0.close() }
            writeSession(now: true, space: space, row: kept)
        }
    }
}

extension Browser {
    /// WebKit binds a popup to its opener's store; ordinary off-list links
    /// need a fresh view. Script/sized popups keep their opener for SSO.
    func openOutsideContainer(_ request: URLRequest, from source: Tab, in space: UUID,
                              configuration: WKWebViewConfiguration, foreground: Bool, beside: Bool) -> Tab? {
        guard source.containerID != nil, let url = request.url,
              Containers.inherited(from: source, going: url) == nil else { return nil }
        guard let config = configuration.copy() as? WKWebViewConfiguration,
              config.responds(to: NSSelectorFromString("_setRelatedWebView:")) else { source.noteBlocked(request.url); return nil }
        // Keep WebKit's sandbox flags, but detach the view tied to the old store.
        let detach = NSSelectorFromString("_setRelatedWebView:")
        typealias Detach = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        unsafeBitCast(config.method(for: detach), to: Detach.self)(config, detach, nil)
        let store = Spaces.store(for: space)
        config.websiteDataStore = store
        config.userContentController = WKUserContentController()
        let tab = Tab(configuration: config)
        guard Containers.usesStore(store, in: tab.web) else {
            tab.close()
            source.noteBlocked(request.url)
            return nil
        }
        if foreground, space != spaceID { switchSpace(to: space) }
        prepare(tab)
        tab.setAddressOptimistically(url)
        if prefs.usesTabGroups { tab.groupID = source.groupID }
        if space == spaceID {
            insert(tab, at: placeForLink(from: source))
            if beside { pair(tab, with: source, onLeft: false) }
        } else if var row = parked[space] {
            row.tabs.append(tab)
            parked[space] = row
            writeSession(now: true, space: space, row: row)
        } else {
            return nil
        }
        tab.web.load(request)
        if foreground { select(tab) }
        return tab
    }
}
