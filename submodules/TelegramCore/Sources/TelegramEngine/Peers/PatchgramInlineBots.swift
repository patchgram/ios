import Foundation
import Postbox
import SwiftSignalKit

// The `@` suggestion list gets its inline bots from the server's top peers, and that list is
// replaced wholesale on every sync — so nothing this device records into it survives, and a bot the
// server has not ranked yet never appears at all. These two lists live beside it and are ours:
//
//   * recents — every bot whose inline result was actually sent from this device,
//   * pinned  — bots the user asked to keep at the top, in the order they should appear.
//
// Both are merged into the suggestion list at display time (see recentlyUsedInlineBots), pinned
// first. A bot can be in both; the pinned list wins for ordering.
public enum PatchgramInlineBots {
    private static let recentLimit = 32

    public static func addLocalRecent(transaction: Transaction, peerId: PeerId) {
        guard let entry = CodableEntry(RecentPeerItem(rating: 1.0)) else {
            return
        }
        transaction.addOrMoveToFirstPositionOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.PatchgramLocalRecentInlineBots,
            item: OrderedItemListEntry(id: RecentPeerItemId(peerId).rawValue, contents: entry),
            removeTailIfCountExceeds: self.recentLimit
        )
    }

    public static func isPinned(transaction: Transaction, peerId: PeerId) -> Bool {
        return transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.PatchgramPinnedInlineBots).contains(where: {
            RecentPeerItemId($0.id).peerId == peerId
        })
    }

    /// Pins a bot, or — when it is already pinned — moves it back to the front. That second
    /// behaviour is the only way to reorder pinned bots without a drag gesture in the suggestion
    /// strip, so pinning an already-pinned bot is deliberately not a no-op.
    public static func pin(transaction: Transaction, peerId: PeerId) {
        guard let entry = CodableEntry(RecentPeerItem(rating: 1.0)) else {
            return
        }
        transaction.addOrMoveToFirstPositionOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.PatchgramPinnedInlineBots,
            item: OrderedItemListEntry(id: RecentPeerItemId(peerId).rawValue, contents: entry),
            removeTailIfCountExceeds: nil
        )
    }

    public static func unpin(transaction: Transaction, peerId: PeerId) {
        transaction.removeOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.PatchgramPinnedInlineBots,
            itemId: RecentPeerItemId(peerId).rawValue
        )
    }

    public static func removeLocalRecent(transaction: Transaction, peerId: PeerId) {
        transaction.removeOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.PatchgramLocalRecentInlineBots,
            itemId: RecentPeerItemId(peerId).rawValue
        )
        self.unpin(transaction: transaction, peerId: peerId)
    }

    /// Peer ids of the pinned bots, most recently pinned first — the order they should be shown in.
    public static func pinnedPeerIds(transaction: Transaction) -> [PeerId] {
        return transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.PatchgramPinnedInlineBots).map {
            RecentPeerItemId($0.id).peerId
        }
    }

    public static func localRecentPeerIds(transaction: Transaction) -> [PeerId] {
        return transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.PatchgramLocalRecentInlineBots).map {
            RecentPeerItemId($0.id).peerId
        }
    }
}

func _internal_patchgramPinInlineBot(postbox: Postbox, peerId: PeerId, pinned: Bool) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if pinned {
            PatchgramInlineBots.pin(transaction: transaction, peerId: peerId)
        } else {
            PatchgramInlineBots.unpin(transaction: transaction, peerId: peerId)
        }
    }
}

func _internal_patchgramIsInlineBotPinned(postbox: Postbox, peerId: PeerId) -> Signal<Bool, NoError> {
    return postbox.transaction { transaction -> Bool in
        return PatchgramInlineBots.isPinned(transaction: transaction, peerId: peerId)
    }
}
