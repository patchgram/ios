import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramUIPreferences
import PatchgramPreferences
import UndoUI
import PatchgramDesignCore

/// Patchgram "Read Actions" ▸ "Mark as Read up to Here", modelled on Tele's message-menu action.
///
/// The local read state moves the way scrolling past the message would move it (so a reply thread's
/// own unread counter follows), and the receipt goes to the server directly: under "Disable read
/// messages" the synchronizer would drop it, and the local mark is usually past the message already.
/// The user asked for the receipt by name, so it is sent whatever the suppression says;
/// `PatchgramReadActionsSettings.confirmReceipt` asks first while the chat's receipts are hidden.
extension ChatControllerImpl {
    func patchgramMarkRead(upTo message: EngineMessage) {
        guard let peerId = self.chatLocation.peerId, peerId == message.id.peerId else {
            return
        }
        let receiptsHidden = PatchgramRuntime.readReceiptsHidden(peerId: peerId)
        guard PatchgramReadActionsSettings.current.confirmReceipt, receiptsHidden else {
            self.patchgramPerformMarkRead(upTo: message)
            return
        }
        let alert = textAlertController(context: self.context, title: patchgramLocalized("Send a read receipt?"), text: patchgramLocalized("Read receipts are off for this chat. The sender will see the messages up to here as read."), actions: [
            TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
            TextAlertAction(type: .defaultAction, title: patchgramLocalized("Mark as Read"), action: { [weak self] in
                self?.patchgramPerformMarkRead(upTo: message)
            })
        ])
        self.present(alert, in: .window(.root))
    }

    private func patchgramPerformMarkRead(upTo message: EngineMessage) {
        let context = self.context
        let chatLocation = self.chatLocation
        context.applyMaxReadIndex(for: chatLocation, contextHolder: self.chatLocationContextHolder, messageIndex: message.index)
        let _ = (context.engine.messages.patchgramSendReadReceipt(peerId: message.id.peerId, threadId: chatLocation.threadId, index: message.index)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] sent in
            guard let self else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let text = sent ? patchgramLocalized("Marked as read up to this message.") : patchgramLocalized("Could not mark as read. Try again later.")
            self.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        })
    }
}
