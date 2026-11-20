import SwiftUI
import WebKit

// fork: the little UI containers have — a menu to put a tab in one, a mark
// to see which it is in, and a list in Settings › Tabs to manage them. No
// picker on ⌘T: a new tab inherits its source tab's container.

/// Container ▸ in a tab's menu: None, each container, New Container….
/// Choosing one moves the tab there, rebuilt and reloaded.
struct ContainerMenu: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab
    @ObservedObject private var containers = Containers.shared

    var body: some View {
        // Pins keep the space's store in v1; a private tab never has one.
        if !tab.shy, !tab.bench, tab.pin == nil {
            Menu("Container") {
                ContainerChoices(current: tab.containerID, list: containers.list) { picked in
                    browser.setContainer(tab, to: picked)
                }
            }
        }
    }

    /// New Container…: its name asked for, made, then `then` with it.
    @MainActor static func askNew(then: ((Container) -> Void)? = nil) {
        Ask.name("New Container", detail: "Its own cookies and sign-ins. A tab in it, and every tab opened from that tab, stays signed in as this container.",
                 placeholder: "Client name", confirm: "Create") { name in
            let made = Containers.shared.add(named: name)
            then?(made)
        }
    }
}

/// The entries both menus share. Checked against `current`.
private struct ContainerChoices: View {
    let current: UUID?
    let list: [Container]
    let pick: (UUID?) -> Void

    var body: some View {
        Toggle("None", isOn: Binding(get: { current == nil }, set: { _ in pick(nil) }))
        if !list.isEmpty { Divider() }
        ForEach(list) { container in
            Toggle(container.name, isOn: Binding(get: { current == container.id }, set: { _ in pick(container.id) }))
        }
        Divider()
        Button("New Container…") { ContainerMenu.askNew { pick($0.id) } }
    }
}

/// The colour mark: a thin bar in the container's colour, down the leading
/// edge of a row in the column or under a tab in the strip. Hovering the
/// tab says the container's name.
struct ContainerMark: ViewModifier {
    @ObservedObject var tab: Tab
    @ObservedObject private var containers = Containers.shared
    /// .leading for the column's rows, .bottom for the strip's tabs.
    let edge: Edge

    func body(content: Content) -> some View {
        if let container = Containers.container(tab.containerID) {
            content
                .overlay(alignment: edge == .leading ? .leading : .bottom) {
                    if let tint = container.tint {
                        Capsule()
                            .fill(tint)
                            .frame(width: edge == .leading ? 3 : nil, height: edge == .leading ? nil : 2)
                            .padding(edge == .leading ? .vertical : .horizontal, 5)
                            .allowsHitTesting(false)
                    }
                }
                .help(container.name)
        } else {
            content
        }
    }
}

// MARK: - the link menu

/// Open Link in Container ▸ in a page's menu over a link. The link's address
/// is WebKit's to know, not ours, so the item hands on WebKit's own Open Link
/// in New Window, marked with the container picked, as Open Link in Split
/// View does; Browser's createWebViewWith takes the mark and opens the address
/// in that container instead of the tab WebKit asked for.
@MainActor
final class ContainerLinkMenu: NSObject {
    static let shared = ContainerLinkMenu()

    private struct Mark {
        weak var page: WKWebView?
        let container: UUID?
        let since: Date
    }
    private var mark: Mark?

    private struct Pick {
        weak var page: WKWebView?
        let container: UUID?
        /// WebKit's Open Link in New Window: its target and action.
        weak var target: AnyObject?
        let action: Selector
        let item: NSMenuItem
    }

    /// The submenu, after `item` (WebKit's Open Link in New Window, already
    /// retitled) and whatever was put after it.
    func add(to menu: NSMenu, after item: NSMenuItem, page: WKWebView, shy: Bool,
             open: (target: AnyObject?, action: Selector?)) {
        guard !shy, let action = open.action, var at = menu.items.firstIndex(of: item) else { return }
        at += 1
        while at < menu.items.count,
              menu.items[at].isAlternate || menu.items[at].identifier?.rawValue == "SearchOpenLinkInSplitView" { at += 1 }
        let sub = NSMenu(title: "Open Link in Container")
        func entry(_ title: String, _ container: UUID?) -> NSMenuItem {
            let one = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            one.target = self
            one.representedObject = Pick(page: page, container: container, target: open.target, action: action, item: item)
            return one
        }
        sub.addItem(entry("None", nil))
        let list = Containers.shared.list
        if !list.isEmpty { sub.addItem(.separator()) }
        for container in list { sub.addItem(entry(container.name, container.id)) }
        sub.addItem(.separator())
        let fresh = NSMenuItem(title: "New Container…", action: #selector(chooseNew(_:)), keyEquivalent: "")
        fresh.target = self
        fresh.representedObject = Pick(page: page, container: nil, target: open.target, action: action, item: item)
        sub.addItem(fresh)
        let top = NSMenuItem(title: "Open Link in Container", action: nil, keyEquivalent: "")
        top.identifier = NSUserInterfaceItemIdentifier("BirchOpenLinkInContainer")
        top.submenu = sub
        menu.insertItem(top, at: at)
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let pick = item.representedObject as? Pick else { return }
        send(pick, container: pick.container)
    }

    /// The name first; the link opens once the container is made. WebKit's
    /// action still knows which link it was for after the question.
    @objc private func chooseNew(_ item: NSMenuItem) {
        guard let pick = item.representedObject as? Pick else { return }
        ContainerMenu.askNew { [weak self] made in self?.send(pick, container: made.id) }
    }

    private func send(_ pick: Pick, container: UUID?) {
        guard let page = pick.page else { return }
        mark = Mark(page: page, container: container, since: Date())
        NSApp.sendAction(pick.action, to: pick.target, from: pick.item)
    }

    /// The container the tab WebKit is asking for now should be in, if the
    /// link menu picked one for this page in the last second: `.some(nil)`
    /// for None. Read once: reading it takes it.
    func take(for page: WKWebView) -> UUID?? {
        defer { mark = nil }
        guard let mark, mark.page === page, Date().timeIntervalSince(mark.since) < 1 else { return nil }
        return .some(mark.container)
    }
}

extension Browser {
    /// Open Link in Container's tab: behind this one, where Open Link in New
    /// Tab's goes, in the container picked rather than the page's.
    func open(_ url: URL, inContainer container: UUID?, from source: Tab) {
        open(url, foreground: false, from: source, link: true, container: .some(Containers.known(container)))
    }
}

// MARK: - Settings › Tabs › Containers

/// Each container with Rename…, its colour and Delete….
struct ContainerList: View {
    @ObservedObject private var containers = Containers.shared
    @State private var site = ""

    var body: some View {
        Rule()
        Line("Sites that inherit containers", "One list for all containers, including subdomains. Empty means none. Sign-in popups keep their opener's container.") {
            EmptyView()
        }
        ForEach(containers.sites, id: \.self) { site in
            Rule()
            Line(site) {
                Pill("Remove") { containers.removeSite(site) }
            }
        }
        Rule()
        HStack(spacing: 10) {
            TextField("app.example", text: $site)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Palette.wash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .onSubmit(addSite)
            Pill("Add", action: addSite)
                .disabled(SpaceRoutes.site(site) == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        ForEach(containers.list) { container in
            Rule()
            Line(container.name, nil) {
                HStack(spacing: 6) {
                    Picker("Colour", selection: Binding(get: { container.colour },
                                                        set: { containers.recolour(container.id, to: $0) })) {
                        ForEach(Container.colourNames.indices, id: \.self) { index in
                            Text(Container.colourNames[index]).tag(index)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Pill("Rename…") {
                        Ask.name("Rename Container", placeholder: container.name, initial: container.name, confirm: "Rename") {
                            containers.rename(container.id, to: $0)
                        }
                    }
                    Pill("Delete…", tint: .red) {
                        Ask.sure("Delete “\(container.name)”?",
                                 detail: "Its tabs close, and its cookies and sign-ins are erased from this Mac. A new container with the same name starts signed out.",
                                 confirm: "Delete", returnCancels: true) {
                            containers.delete(container.id)
                        }
                    }
                }
            }
        }
    }

    private func addSite() {
        containers.addSite(site)
        site = ""
    }
}

// MARK: - ⌘E: a new tab in a container, picked by typing

/// New Tab in Container… (⌘E): a field like ⌘T's with the containers under
/// it, narrowed as you type. A name that matches one picks it; a name that
/// matches none offers to make it. Return opens a new tab there.
@MainActor
final class ContainerPicker: ObservableObject {
    static let shared = ContainerPicker()

    /// One row under the field.
    enum Pick: Equatable, Hashable {
        case none
        case existing(UUID)
        case create(String)
    }

    /// The window it is up in, if any: one at a time, like a menu.
    @Published private(set) var window: ObjectIdentifier?
    @Published var typed = "" { didSet { selected = 0 } }
    @Published var selected = 0
    private weak var browser: Browser?

    func showing(in browser: Browser) -> Bool { window == ObjectIdentifier(browser) }

    /// ⌘E: up, or put away when already up there, as ⌘T's field is.
    func toggle(in browser: Browser) {
        if showing(in: browser) { hide(); return }
        self.browser = browser
        typed = ""
        window = ObjectIdentifier(browser)
    }

    func hide() {
        window = nil
        browser = nil
    }

    var rows: [Pick] { ContainerPicker.rows(for: typed, in: Containers.shared.list) }

    func move(_ step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        selected = (selected + step + count) % count
    }

    func chooseSelected() {
        let rows = rows
        guard rows.indices.contains(selected) else { return }
        choose(rows[selected])
    }

    func choose(_ pick: Pick) {
        guard let browser else { return hide() }
        hide()
        let container: UUID?
        switch pick {
        case .none: container = nil
        case .existing(let id): container = id
        case .create(let name): container = Containers.shared.add(named: name).id
        }
        browser.newTab(container: .some(container))
    }

    /// What the list shows for what was typed. Nothing typed: None, then
    /// every container. Otherwise the containers whose names start with it,
    /// then those that contain it, case aside; None if it starts "none"; and
    /// Create for a name no container has exactly — first when nothing else
    /// matches, so Return makes it, and last otherwise, so Return takes the
    /// match ("temp" picks Temp; "Acme" makes Acme).
    nonisolated static func rows(for typed: String, in list: [Container]) -> [Pick] {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = name.lowercased()
        guard !query.isEmpty else { return [.none] + list.map { .existing($0.id) } }
        let lowered = list.map { ($0, $0.name.lowercased()) }
        let starts = lowered.filter { $0.1.hasPrefix(query) }.map(\.0)
        let within = lowered.filter { !$0.1.hasPrefix(query) && $0.1.contains(query) }.map(\.0)
        var out: [Pick] = (starts + within).map { .existing($0.id) }
        if "none".hasPrefix(query) { out.append(.none) }
        if !lowered.contains(where: { $0.1 == query }) && query != "none" {
            out.append(.create(name))
        }
        return out
    }
}

/// The picker over the page, in the window it was asked for in.
struct ContainerPickerOverlay: View {
    let browser: Browser
    @ObservedObject private var picker = ContainerPicker.shared
    @ObservedObject private var containers = Containers.shared
    @FocusState private var focused: Bool

    var body: some View {
        if picker.showing(in: browser) {
            ZStack {
                // The page, out of the way, as under ⌘T's field.
                Rectangle()
                    .fill(Palette.ground.opacity(0.74))
                    .ignoresSafeArea()
                    .onTapGesture { picker.hide() }
                VStack(spacing: 8) {
                    field
                    list
                }
                .frame(width: 520)
                .padding(.bottom, 60)
            }
            .transition(.opacity)
            .onAppear {
                // After the page has let the keys go.
                DispatchQueue.main.async { focused = true }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(Palette.muted)
            TextField("New tab in container", text: $picker.typed)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .foregroundStyle(Palette.ink)
                .focused($focused)
                .onSubmit { picker.chooseSelected() }
                .onKeyPress(.upArrow) { picker.move(-1); return .handled }
                .onKeyPress(.downArrow) { picker.move(1); return .handled }
                .onKeyPress(.escape) { picker.hide(); return .handled }
        }
        .frame(height: 22)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 24, y: 8)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(picker.rows.enumerated()), id: \.element) { index, pick in
                PickRow(pick: pick, picked: index == picker.selected)
                    .contentShape(Rectangle())
                    .onTapGesture { picker.choose(pick) }
            }
        }
        .padding(6)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.07), radius: 20, y: 6)
    }

    private struct PickRow: View {
        let pick: ContainerPicker.Pick
        let picked: Bool
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 10) {
                mark.frame(width: 14, height: 14)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if picked {
                    Text("↩")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(picked ? Palette.wash : hovering ? Palette.hover : .clear)
            )
            .onHover { hovering = $0 }
        }

        private var title: String {
            switch pick {
            case .none: return "No container"
            case .existing(let id): return Containers.container(id)?.name ?? ""
            case .create(let name): return "Create “\(name)”"
            }
        }

        @ViewBuilder private var mark: some View {
            switch pick {
            case .none:
                Image(systemName: "circle.dashed").font(.system(size: 12)).foregroundStyle(Palette.muted)
            case .existing(let id):
                Circle().fill(Containers.container(id)?.tint ?? Palette.faint).frame(width: 10, height: 10)
            case .create:
                Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
            }
        }
    }
}
