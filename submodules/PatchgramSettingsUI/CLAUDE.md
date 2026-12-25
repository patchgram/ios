# PatchgramSettingsUI

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## New Design ▸ Profile: the design preview

The gear beside the Profile switch (`ItemListSwitchItem`'s `exampleAction` button with `exampleIconName`) opens
`PatchgramProfilePreviewScreen`: your own profile with a glass button over it, whose menu picks the design (Custom or
Telegram). That is the only place the design is picked: the row itself is not tappable and only names the design. While New
Design is off (or Old Design is on) the gear stays, dimmed and inert (`exampleEnabled`), like the row's switch.

- **The page is the real screen**, made by `makePeerInfoController(mode: .myProfile)`: today's `PeerInfoScreenImpl` or
  `ProfileScreen`, by the same route as any profile (the server's Profile v2 killswitch included). So everything a
  profile reads from the settings (hidden phone number, badges, name fixes) shows by itself; never draw it here.
- **Picking a design stores it** (`patchgramSetProfileStyle`) and builds the page anew. It
  also turns the Profile switch on when it was off (the button reads "Off" then). A picture of the old page is held over
  the switch: the old page reads the design on its next layout and would show a mix of the two.
- **The design changes while a profile is alive**: the old page goes on updating under the picture, and so does a profile
  lower in the navigation stack. A `ComponentView` in the profile must get the same component type in both designs, or
  hold the two under their own ids in a `ZStack`: the header's wallet balance pill changed its background's type and
  crashed ("Could not cast value of type …", 2026-12-25).
- **The page has no UIKit parent**, so its `navigationController` is nil and none of its pushes go anywhere. The preview
  passes on what a parent would: the layout, the appearance calls, the back button (`transitionNavigationBar`,
  `previousItem`, `backPressed`) and the status bar style.
- **Taps open nothing** (`PatchgramProfilePreviewContentView`). A touch goes to the nearest view with an enabled pan
  recognizer, never to the row or button under the finger, and a recognizer that never fails holds back the taps and long
  presses that sit on the panning views themselves. Exceptions: the back button and the page's tab strip
  (`HorizontalTabsComponent.View`; the gift and story collection strips are other components and stay off, since their
  "+" opens a screen). `ContextGesture` opens its menu from its own timer, whatever its state, so the ones above the
  touched view (the media and story grids') are switched off in the hit test.
- **The drag down from the expanded photo opens no viewer** there. It is a scroll, so the tap blocking does not see it:
  both screens arm it only on a page with a navigation controller (`canOpenAvatarByDragging`, `canOpenGalleryFromPhoto`).
  Do the same for any other scroll or drag that opens something.
- The page's bottom inset is raised by the button, so its last rows and its own bottom buttons stay clear of it.
- The button's glass and the menu are `GlassBackgroundView`s and follow the Liquid Glass settings by themselves. The
  button keeps the width of the longest title, so the glass a closing menu morphs back into does not change size.
