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

    var body: some View {
        ForEach(containers.list) { container in
            Rule()
            Line(container.name, nil) {
                HStack(spacing: 6) {
                    Picker("Colour", selection: Binding(get: { container.colour },
                                                        set: { containers.recolour(container.id, to: $0) })) {
                        ForEach(Spaces.colourNames.indices, id: \.self) { index in
                            Text(Spaces.colourNames[index]).tag(index)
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
}
