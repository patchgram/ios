import SwiftUI
import TDShim
import WatchKit

struct ChatListView: View {
    @Environment(TDClient.self) private var client
    let store: ChatListStore

    @State private var dismissedLastError: String? = nil
    @State private var opener = ChatOpener()
    @State private var showArchive = false
    /// The folder to return to when the archive pops. Captured at push time because the archive
    /// reuses the store's one current-folder slot, and restoring anything else would leave the
    /// main screen showing archived chats.
    @State private var folderBeforeArchive: ChatList = .chatListMain
    /// The pull-down reveal, done the way the phone does it: the row is not in the list at all
    /// until the user overscrolls past the top by a deliberate margin, and it leaves the list
    /// again once they scroll back down. A row merely parked above the fold — the first
    /// attempt — surfaced on the smallest nudge, which made the archive look like part of the
    /// main list.
    @State private var archiveRevealed = false
    /// Bound to the outer chat-list `List`. Re-asserted after every pill tap so the
    /// digital crown stays glued to the chat list, never the pill bar's horizontal
    /// ScrollView (where rotation has no useful effect). watchOS otherwise routes
    /// the crown to the most-recently-interacted scrollable.
    @FocusState private var listFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if case .failed(let message) = store.loadState(for: store.currentFolder) {
                        banner(text: message, kind: .retry)
                    }
                    if let err = client.lastError, dismissedLastError != err {
                        banner(text: err, kind: .dismiss)
                    }
                    content(proxy: proxy)
                }
                .navigationDestination(item: $opener.target) { target in
                    MessageListView(row: target.row, store: target.store)
                }
                .navigationDestination(isPresented: $showArchive) {
                    ArchiveChatListView(store: store, opener: opener, makeStore: makeHistoryStore)
                }
                // Restored here, not in the archive view's onDisappear: a push to a chat also
                // fires that onDisappear, and restoring mid-visit put the main folder behind an
                // archive the user was still inside.
                .onChange(of: showArchive) { _, isShown in
                    if isShown {
                        folderBeforeArchive = store.currentFolder
                    } else {
                        store.setCurrentFolder(folderBeforeArchive)
                    }
                }
                .navigationTitle("Chats")
                .navigationBarTitleDisplayMode(.inline)
                // `.toolbar(.visible)` forces the nav-bar container to
                // materialize on the chat list. Without it, watchOS-26 skips
                // chrome on a NavigationStack root view, leaving only the
                // status row (clock top-right). The push to MessageListView
                // then has to grow that minimal status row into a full glass
                // nav bar with back chevron + title + trailing avatar, which
                // glitches mid-reshape. With the bar present here, the push
                // only has to morph content, not allocate a new glass surface.
                .toolbar(.visible, for: .navigationBar)
                // Must live INSIDE the NavigationStack so the modifier's
                // .navigationDestination(isPresented:) attaches to it.
                .accountSwitcherSheet(presentation: .push, logoutAffordance: .allowed)
            }
        }
        .accessibilityIdentifier("chatListView")
        // The chat list is the first screen every logged-in session lands on, which makes it the
        // one reliable place to warm the Patchgram badge snapshot. Repeated visits are free —
        // the store refetches only once its staleness interval has passed.
        .task {
            PatchgramBadgeStore.shared.refreshIfStale()
            // Badge custom-emoji artwork resolves through the active account's TDLib client.
            PatchgramEmojiBadgeCache.shared.adopt(client: client)
        }
    }

    @ViewBuilder
    private func content(proxy: ScrollViewProxy) -> some View {
        // One List for all states. Keeping the surrounding container stable across
        // loading/empty/populated transitions means the FolderPillBar row keeps its
        // SwiftUI identity — and its inner horizontal ScrollView keeps its offset —
        // across folder switches.
        let folderLoadState = store.loadState(for: store.currentFolder)
        List {
            if store.archivedChatsCount > 0 && archiveRevealed {
                archiveRow
                    .id("archiveRow")
                    .listRowBackground(Color.clear)
            }
            if store.pills.count > 1 {
                FolderPillBar(pills: store.pills, onSelect: { pill in
                    switchTo(pill: pill, proxy: proxy)
                }, onUserInteraction: {
                    listFocused = true
                })
                .id("folderPillBarRow")
                // Negative bottom inset compresses the natural ~23pt gap between
                // the pill row and the first chat row down to ~8pt.
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: -15, trailing: 0))
                .listRowBackground(Color.clear)
                // Belt-and-suspenders: also catch tap-only cases (no scroll offset change)
                // via a simultaneous drag gesture. The onUserInteraction callback on
                // FolderPillBar handles the horizontal-pan case via onScrollGeometryChange.
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0).onEnded { _ in
                        listFocused = true
                    }
                )
            }
            if store.chats.isEmpty {
                emptyStateRow(loadState: folderLoadState)
            } else {
                ForEach(Array(store.chats.enumerated()), id: \.element.id) { idx, row in
                    Button {
                        opener.open(row, makeStore: makeHistoryStore)
                    } label: {
                        ChatRowView(
                            row: row,
                            onRequestDownload: { store.requestFileDownload(fileId: $0) },
                            onCancelDownload: { store.cancelFileDownload(fileId: $0) }
                        )
                    }
                    .buttonStyle(.plain)
                    // Tighter platter than the List default; mirrors the watch design's cell.
                    .listRowInsets(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
                    .onAppear { store.ensureChatsLoaded(near: idx) }
                }
            }
        }
        .listStyle(.plain)
        .focused($listFocused)
        .onAppear { listFocused = true }
        // The archive gesture. Crown and drag both rubber-band past the top edge, driving the
        // adjusted offset negative; a pull deeper than the threshold reveals the row (with a
        // click, so the reveal is felt), and scrolling back down past it re-hides it. The
        // threshold is what makes the reveal deliberate — a stray half-row nudge stays short
        // of it and the archive stays out of sight.
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            if !archiveRevealed, store.archivedChatsCount > 0, offset < -60 {
                withAnimation { archiveRevealed = true }
                WKInterfaceDevice.current().play(.click)
            } else if archiveRevealed, offset > 90 {
                withAnimation { archiveRevealed = false }
            }
        }
        // Bar is intentionally visible (forced by `.toolbar(.visible, for:
        // .navigationBar)` on the body chain). When folder pills are present,
        // pull the pill row up by 24pt to tuck it under the bar's bottom edge
        // — without that, the natural top-of-list inset leaves an awkward gap
        // between the bar and the pill row. Plain chat rows (no pills) sit at
        // the natural top.
        .padding(.top, store.pills.count > 1 ? -20 : 0)
    }

    private func makeHistoryStore(for row: ChatRow) -> ChatHistoryStore? {
        guard let loader = client.makeChatHistoryLoader() else { return nil }
        return ChatHistoryStore(
            chatId: row.id,
            chatType: row.chatType,
            lastReadInboxMessageId: row.lastReadInboxMessageId,
            lastReadOutboxMessageId: row.lastReadOutboxMessageId,
            unreadCount: row.unreadCount,
            lastMessageId: row.lastMessageId,
            loader: loader,
            selfUserId: client.me?.id,
            userNames: client.userNames,
            draftText: row.draftText,
            coalesceUpdates: true
        )
    }

    @ViewBuilder
    private func emptyStateRow(loadState: LoadState) -> some View {
        Group {
            if loadState == .loadingFirstPage {
                LoadingView(label: "Loading chats…")
            } else {
                Text(store.folders.isEmpty ? "No chats yet" : "No chats in this folder")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .listRowBackground(Color.clear)
    }

    private func switchTo(pill: FolderPill, proxy: ScrollViewProxy) {
        // Animate the row set so a folder change reads as a transition, not a snap.
        withAnimation(.easeInOut(duration: 0.3)) {
            store.setCurrentFolder(pill.chatList)
        }
        // Reset outer vertical scroll to the top. The pill bar row keeps its SwiftUI
        // identity (single List across all states + stable `.id("folderPillBarRow")`),
        // so the inner horizontal ScrollView's offset survives the folder switch.
        withAnimation {
            proxy.scrollTo("folderPillBarRow", anchor: .top)
        }
        // Re-claim crown focus for the outer List — otherwise the pill tap leaves
        // crown focus on the horizontal pill ScrollView.
        listFocused = true
    }

    private enum BannerKind { case retry, dismiss }

    @ViewBuilder
    private func banner(text: String, kind: BannerKind) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.caption2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch kind {
            case .retry:
                Button("Retry") { store.retry() }
                    .font(.caption2)
                    .buttonStyle(.borderedProminent)
            case .dismiss:
                Button {
                    dismissedLastError = client.lastError
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.thinMaterial)
    }
}


private extension ChatListView {
    /// The row above the chat list, revealed by scrolling up — Telegram's archive affordance.
    var archiveRow: some View {
        Button {
            showArchive = true
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(Color.gray.opacity(0.35))
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                Text("Archived Chats")
                    .font(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if store.archivedUnreadCount > 0 {
                    Text("\(store.archivedUnreadCount)")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Capsule().fill(Color.gray))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("archivedChatsRow")
    }
}

/// The archive, pushed from the hidden row. Reuses the store's one projection by switching its
/// current folder for the duration of the visit — the row view, the opener and the pagination
/// all come along for free; ChatListView switches the folder back when this pops.
private struct ArchiveChatListView: View {
    let store: ChatListStore
    let opener: ChatOpener
    let makeStore: (ChatRow) -> ChatHistoryStore?

    var body: some View {
        List {
            if store.chats.isEmpty {
                Group {
                    if store.loadState(for: .chatListArchive) == .loadingFirstPage {
                        LoadingView(label: "Loading archive…")
                    } else {
                        Text("No archived chats")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .listRowBackground(Color.clear)
            } else {
                ForEach(Array(store.chats.enumerated()), id: \.element.id) { idx, row in
                    Button {
                        opener.open(row, makeStore: makeStore)
                    } label: {
                        ChatRowView(
                            row: row,
                            onRequestDownload: { store.requestFileDownload(fileId: $0) },
                            onCancelDownload: { store.cancelFileDownload(fileId: $0) }
                        )
                    }
                    .buttonStyle(.plain)
                    .onAppear { store.ensureChatsLoaded(near: idx) }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Archive")
        .navigationBarTitleDisplayMode(.inline)
        // .task, not .onAppear: it runs once per push, so returning here from a chat does not
        // re-switch a folder the store is already on.
        .task {
            store.setCurrentFolder(.chatListArchive)
        }
    }
}
