# PatchgramPreferences

Settings whose behaviour spans several modules. Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram show touches

Patchgram → Settings → "Show touches" (`PatchgramSettings.showTouches`, off by default, `pg://settings/show-touches`)
draws a circle under every finger with a short fading trail, for screen recordings of bug reports. It is stored on
the device only: **not a profile field**, so it never reaches the backend. `Display/Source/PatchgramTouchIndicators.swift`
draws it; the app's `UIApplication.sendEvent` override (`Telegram-iOS/Application.swift`) hands it every event after
delivering it, so it only observes and costs one `Bool` read per event when off. Indicators are plain `CALayer`s in a
`zPosition`-topmost container of the touch's own window (layers are invisible to hit testing), which covers the
keyboard window's in-process overlays too. The system keyboard's keys are touched in another process, so they show
nothing, and an indicator in the main window stays under the keyboard.

## Patchgram unlimited pinned chats

Appearance → Chats & Channels → "Unlimited Pinned Chats" (`PatchgramSettings.unlimitedPinnedChats`, on by
default, mirrored to `PatchgramRuntime`): a pin past the server's limit is kept on the device instead of
showing the limit screen. Root and archive: the pin is an ordinary entry of Postbox's pinned list, and
`PatchgramLocalPinnedChats` (ordered lists 1100/1101, **not** 1003+, which
`applicationSpecificOrderedItemListCollectionId` owns) marks which entries the server does not know. Every
path that talks to or hears from the server about pins (`addSynchronizePinnedChatsOperation`'s snapshot,
`synchronizePinnedChats`, the `updatePinnedDialogs` replay, `ResetState`, `Holes`) strips them with
`serverItemIds` and stores the result through `merging`; a new path that writes the server's pinned list
without `merging` silently unpins them. Unpinning a server pin promotes the topmost local pin, so local pins
drift back to the server as room frees. Folders: a local pin is a pinned peer that is **not** in
`includePeers.peers` (`addLocalPinnedPeer`); `apiFilter` drops it and `withLocalOnlyPeers` re-grafts it. Local
pins live in the account's Postbox and are lost on logout.

## Patchgram: restriction reasons

A bot, channel, group or message is hidden only by a restriction rule for every platform (`"all"`: the server
withholds it from every client). Platform rules (`law-ios`, `porn-ios`, the platforms the app config adds through
`restriction_add_platforms`) are store policy enforced by the client alone and are ignored:
`RestrictionRule.patchgramBlocksAccess` in `TelegramCore/Sources/Utils/PeerUtils.swift` is the one gate, read by
`Peer.restrictionText` (every chat, bot and Web App check) and `RestrictedContentMessageAttribute.platformText`
(`PlatformRestrictionMatching`, every message bubble). The "sensitive" rule is not a block: it keeps `appliesTo` and
the sensitive-content flow.

## Patchgram hide my story view

Misc → Stories → "Hide my view" (`PatchgramRuntime.hideMyStoryView`, Premium) holds back `stories.readStories` and
`stories.incrementStoryViews` only. A watched story is still marked as watched on this device
(`_internal_markStoryAsSeen`), so the rings in the chat list, its header and the profile clear. The server's
`max_read_id` then stays behind this device's: a path that stores the server's value must go through
`_internal_mergedStoryMaxReadId`, or the next story list refresh makes those stories unseen again.

## Patchgram device name

The pencil beside the device's name in the current session's sheet (Settings → Devices, `RecentSessionScreen`)
changes the `device_model` this account's session reports in `initConnection`. Empty restores the device's own name
(`PatchgramDeviceName`). Per account, not a profile field. Misc → Security & Sessions → Change Device Name and
`pg://settings/device-name` open Devices with that sheet over it and the pencil pulsing
(`recentSessionsController(opensCurrentSessionDeviceName:)`, `RecentSessionScreen(highlightsDeviceNameButton:)`).

"Device Name for All Sessions" on the same page (`PatchgramSettings.globalDeviceName` / `globalDeviceNameValue`,
device-local, not a profile field; `pg://misc/security-sessions/device-name-for-all-sessions`) gives every signed-in
account, and the one being signed in to, the same name. `SharedAccountContextImpl` hands every account in
`activeAccountContexts` to `applyGlobalDeviceName` whenever the accounts or the setting change:

- **Once per revision.** `globalDeviceNameRevision` moves on every switch-on and every new value; an account records
  the revision it took (`NetworkSettings.globalDeviceNameRevision`). A session renamed by hand afterwards keeps its
  name until the shared one changes, which renames it again.
- Switching off clears the account's revision and gives the device's own name back only to accounts still showing the
  shared name.
- `Network.updateDeviceModelName` reconnects only when the name differs, so a connected account sends the name at
  once and one that is not connected with its next `initConnection`. The sign-in account stores it in the same
  postbox, so the session a sign-in creates is named from its first connection.

- **It is stored in the account's `NetworkSettings` (`deviceName`)**, not in the Patchgram settings: every process that
  connects reads it through `initializedNetwork`, and an extension reporting the default name would put it back.
- `Network.updateDeviceModelName` changes the context's `MTApiEnvironment`; both engines (`MTProto.m`,
  `RustNetworkSession.swift`) reset the connection on a changed `deviceModel`, as on a changed language, and the changed
  `apiInitializationHash` makes them send `initConnection` again.
- The current session's icon comes from the device's own name, since a typed one says nothing about the model.

## Patchgram tab icons

Patchgram ▸ Appearance ▸ Tabs picks Default or Holiday (Telegram 13.6's New Year icons) for each tab: a button beside the
switch of Contacts, Calls and News, a row of its own for Chats and Settings (`PatchgramSettings.tabIcons`, one stored key
and profile field per tab, `contactsTabIcon` … `settingsTabIcon`; the range is mirrored in the backend's `profiles.ts`).
Nothing follows the date: upstream's `useSpecialTabBarIcons()` is gone.

- `PatchgramTab` (TelegramCore) names each tab's image and animation. A tab follows `PatchgramRuntime.tabIconSignal` and
  sets its item through `UITabBarItem.setPatchgramTabIcon`. **The animation name is set before the image**: both tab bars
  redraw an item when its image is set, and read the animation then.
- **An icon crossfades when the tab's animation name changes** (`TabBarComponent`'s `iconIdentity`; `TabBarItemNode.iconName`
  in Old Design). Under Reduce Motion there is no animation name, so the image changes at once.
- **A tab that stays keeps its node** when tabs come and go or an icon changes (`TabBarNode.reloadTabBarItems`, and the
  preview keeps its `UITabBarItem`s), and the selection is moved to the tab's new place together with the items. Made
  anew, the selected tab went blank until its animation loaded.
- With several accounts the Settings tab shows the account's picture; an icon other than Default replaces it.
- A new style needs the five images (`Chat List/Tabs/<Style>/`), the five `Tab<Name><Style>` animations and a higher
  maximum in `PatchgramSettingsProfile` and the backend.
