# Birch roadmap

Birch's own list: containers and the fork. Upstream's list is
[ROADMAP.md](ROADMAP.md), written by `./ideas`, and is left untouched so
upstream merges stay clean.

## Done

### Settings › Containers

A page of its own: the containers and their allow list, plus switches for
the behaviours below that still need trying out (each on by default):
Delete a container when its last tab closes, New tabs open in the current
group, and Line beside open groups.

### Containers clean up after themselves

A container is deleted, store and sign-ins with it, when its last tab closes
or moves out of it (in every window and parked space). One made in Settings
stays until a tab of its has closed. White and Yellow join the container
colours; spaces keep upstream's palette.

### ⌘T in a group stays in it

A new tab opened from a tab in a group joins that group, and an empty tab
already in that group is reused. The + button always opens a tab in no
group, so there's a way out when every tab is grouped. Open groups in the column have a thin line
down their tabs' indent, so two open groups read apart.

### ⌘E: New Tab in Container…

A field like ⌘T's with the containers listed under it, narrowed as you type
(File › New Tab in Container…, rebindable in Settings › Keyboard).

- Names that start with what's typed come first, then names that contain
  it, case aside: `temp` → **Temp**, and Return opens a new tab there.
- A name no container has gets **Create “Acme”**: first when nothing else
  matches, so Return makes it and opens the tab in it; last otherwise.
- **No container** is in the list, for a plain tab even from a container tab.
- ↑/↓ move, Return opens, Escape, a click outside or ⌘E again closes it.

⌘E is "Use Selection for Find" in Safari and TextEdit; Birch never had
that command, so nothing moved. ⌘T checks the destination before inheriting the active tab’s container.

### Only allowed sites inherit a container

Settings › Containers has one shared allow list. Add a domain or a
URL; its subdomains count too. An empty list means nothing inherits.

Links, previews, and Duplicate check the destination. A blank tab or split
pane waits until its first address is submitted, then checks that address.
Off-list tabs use the space's everyday session. Existing tabs, restored
sessions and twins keep their saved container; explicit choices in ⌘E or
container menus always win.

Script/sized sign-in popups keep the opener's container so SSO can complete.
Ordinary target=_blank links and the link context menu follow the list.
Redirects and navigation within an existing tab keep that tab's container.

## Later

- **Pins with a container**: a pin that opens in its own container. Today pins keep the
  space's store; a container tab that gets pinned keeps its container until
  relaunch, then comes back with none.
- **Twins follow a container change**: with Same tabs in every window on, a
  tab moved to another container in one window doesn't move in the others.

## Known gaps

- The Python probe scripts in `Tests/*.py` still look for the
  “Search (test)” folder; Birch's test runs use “Birch (test)”.
- Chrome import needs macOS to allow Birch to read Chrome's data: choose the
  folder in Bring Things Over, or give Birch Full Disk Access.
