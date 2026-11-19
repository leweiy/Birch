# Container inheritance allow list

Goal: one shared list in Settings › Tabs › Containers. Empty means no inheritance.
The approved behavior is recorded in ROADMAP-BIRCH.md. Explicit choices and
restoring an existing tab bypass inheritance; script/sized sign-in popups keep
the opener's store so SSO still works.

- [x] Add regression tests for empty-list behavior, domain boundaries, source vs destination checks, splits, explicit choices and popup requests.
- [x] Keep the list in Store.settings (not sync), using SpaceRoutes' normalization/matching. Add/remove with the existing Settings row pattern.
- [x] Hook newTab, open, Split View and peeks into one inheritance helper. Intercept ordinary WebKit new-tab requests before loading an off-list link, preserving its request and split/foreground choice.
- [x] Run container and routing tests, build signed Birch, install locally without quitting the running app. Update roadmap and commit locally.

Risks: off-list links deliberately use the everyday session. Existing tabs are
never moved automatically. Redirects within a tab keep that tab's store.

Review resolved: form targets follow the list; parked openers use their owning
space. The supplied WebKit configuration is copied to retain sandbox flags,
then detached from the opener. A runtime check of the actual WebKit page store
fails closed if APIs are unavailable or the store differs. Tests include real
WebKit links, forms and a sandboxed frame whose destination script stays disabled.
