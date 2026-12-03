Run from the repository root:

```sh
sh Tests/PatchgramCompactChatList/run.sh
```

The tests exercise the production geometry helper with adaptive sidebar widths, hidden topic prefixes,
large fonts and folder tags, plus the production runtime refresh signal when enabling,
disabling and repeatedly reapplying the same preference.

Compact avatar scaling (1.5) and one-line message previews follow
[Swiftgram's ChatListItem](https://github.com/Swiftgram/Telegram-iOS/blob/cf8b23beaaac4126a396337ac2d5be13f9f76b66/submodules/ChatListUI/Sources/Node/ChatListItem.swift).
Patchgram measures the row to fit the preview and shows only the author/message in the compact preview. Folder tags retain their own space.

Device checks: toggle both directions without relaunching; inspect ordinary chats,
forums with long/custom-emoji topic names, drafts, media previews, unread badges,
avatars without photos and folder tags in both Old Design and the regular design.
