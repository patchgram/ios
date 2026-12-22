# MinimizedContainer

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Old Design: what outlives the switch

Switching Old Design first restyles the live interface in place (the presentation data changes, every navigation
controller relays out), then rebuilds the root controller. The minimized-app container (a collapsed mini app or browser
above the tab bar) is not rebuilt: it is kept per account in `SharedApplicationContext.minimizedContainer` and the new
`TelegramRootController` adopts it, so the mini app keeps running. Its nodes are therefore laid out in both designs, and
a design value read once in `init` goes stale: read it on every layout (`MinimizedContainer.swift`,
`MinimizedHeaderNode.swift`). **A `ComponentView` there must get the same component type in both designs**:
`ComponentView` never replaces the view it made first, `Component._update` force-casts it, and build 118 crashed on the
header's close button (`BundleIconComponent` in Old Design, `Image` in glass). Other screens choose different component
types by design too (`BirthdayPickerScreen`, `StoryStealthModeSheetScreen`, …); they are safe only because they are not
alive across a switch.
