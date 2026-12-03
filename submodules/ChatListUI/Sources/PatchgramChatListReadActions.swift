import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ContextUI
import AlertUI
import PresentationDataUtils
import UndoUI
import TelegramUIPreferences
import PatchgramPreferences
import PatchgramDesignCore

// Patchgram "Read Actions" in the chat list (Patchgram → Messages → Read Actions), after Tele.
//
// - "Read and Send Receipt": while "Disable read messages" keeps this chat's reads on the device, the stock
//   "Mark as Read" clears the badge here only. This one also tells the server, up to the chat's newest
//   message. Forums are left out: their topics are read one by one, and this receipt reads the chat's own
//   history, not its topics.
// - "Read Mentions" / "Read Reactions": clear only the @ or the heart badge, without reading the chat.
//   They follow "Disable read messages" like every other read (with it on, the badge clears here only).

func patchgramChatListReadActionItems(context: AccountContext, peerId: EnginePeer.Id, isSavedMessages: Bool, isForum: Bool, isUnread: Bool, unseenMentionCount: Int, unseenReactionCount: Int, chatListController: ChatListMenuHost?) -> [ContextMenuItem] {
    let settings = PatchgramReadActionsSettings.current
    var items: [ContextMenuItem] = []

    if settings.chatListReceipt, !isSavedMessages, !isForum, PatchgramRuntime.readReceiptsHidden(peerId: peerId) {
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Read and Send Receipt"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Read"), color: theme.contextMenu.primaryColor)
        }, action: { [weak chatListController] _, f in
            f(.default)
            patchgramConfirmReadReceipt(context: context, present: { [weak chatListController] c in
                chatListController?.present(c, in: .window(.root))
            }, perform: { [weak chatListController] in
                if isUnread {
                    let _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).startStandalone()
                }
                let _ = (context.engine.messages.patchgramSendReadReceipt(peerId: peerId, threadId: nil, index: nil)
                |> deliverOnMainQueue).startStandalone(next: { [weak chatListController] sent in
                    patchgramPresentReadToast(context: context, text: sent ? patchgramLocalized("Marked as read. The sender sees it.") : patchgramLocalized("Could not mark as read. Try again later."), controller: chatListController)
                })
            })
        })))
    }

    if settings.chatListMentions, unseenMentionCount > 0, peerId.namespace != Namespaces.Peer.SecretChat {
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Read Mentions"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Mention"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            let _ = context.engine.messages.patchgramReadAllMentions(peerId: peerId, threadId: nil).startStandalone()
        })))
    }

    if settings.chatListReactions, unseenReactionCount > 0, peerId.namespace != Namespaces.Peer.SecretChat {
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Read Reactions"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Reactions"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            let _ = context.engine.messages.patchgramReadAllReactions(peerId: peerId, threadId: nil).startStandalone()
        })))
    }

    return items
}

/// Runs `perform` at once, or after a question when "Ask Before Sending" is on. Only called for chats whose
/// receipts are hidden, which is the case the question is about.
func patchgramConfirmReadReceipt(context: AccountContext, present: @escaping (ViewController) -> Void, perform: @escaping () -> Void) {
    guard PatchgramReadActionsSettings.current.confirmReceipt else {
        perform()
        return
    }
    let alert = textAlertController(context: context, title: patchgramLocalized("Send a read receipt?"), text: patchgramLocalized("Read receipts are off for this chat. The sender will see the chat as read."), actions: [
        TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
        TextAlertAction(type: .defaultAction, title: patchgramLocalized("Mark as Read"), action: {
            perform()
        })
    ])
    present(alert)
}

private func patchgramPresentReadToast(context: AccountContext, text: String, controller: ViewController?) {
    guard let controller else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
}

/// "Read All" for the whole chat list (the All Chats tab and the Chats tab bar item): every unread chat
/// outside the archive, as the edit-mode toolbar's "Read All" does on All Chats. Follows "Disable read
/// messages" like that toolbar button.
func patchgramReadAllChatsContextItem(context: AccountContext, title: String) -> ContextMenuItem {
    return .action(ContextMenuActionItem(text: title, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadAll"), color: theme.contextMenu.primaryColor)
    }, action: { _, f in
        f(.default)
        let _ = context.engine.messages.markAllChatsAsReadInteractively(items: [(groupId: .root, filterPredicate: nil)]).startStandalone()
    }))
}

/// Whether the "Read All" item belongs in a menu: the setting is on, the menu is about the whole list, and
/// something outside the archive is unread.
func patchgramAllChatsHaveUnread(context: AccountContext, isAllChatsTab: Bool) -> Signal<Bool, NoError> {
    guard isAllChatsTab, PatchgramReadActionsSettings.current.readAllChats else {
        return .single(false)
    }
    return context.engine.messages.unreadChatListPeerIds(groupId: .root, filterPredicate: nil)
    |> map { !$0.isEmpty }
}
