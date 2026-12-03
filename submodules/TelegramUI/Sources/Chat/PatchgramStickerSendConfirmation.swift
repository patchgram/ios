import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import ContextUI
import StickerPeekUI
import PatchgramDesignCore

/// Patchgram "Confirm Before Sending" for stickers: the sticker is shown as its pack preview shows it on a long
/// press (blurred background, the sticker large) with that preview's send actions as its menu.
extension ChatControllerImpl {
    func patchgramConfirmStickerSending(file: TelegramMediaFile?, resend: ((_ silent: Bool, _ schedule: Bool) -> Void)? = nil, completion: @escaping () -> Void) {
        guard let file, file.isSticker || file.isAnimatedSticker || file.isVideoSticker else {
            self.patchgramConfirmMediaSending(enabled: true, text: patchgramLocalized("Send this sticker?"), completion: completion)
            return
        }
        guard self.patchgramSendConfirmation == nil else {
            return
        }
        let presentationData = self.presentationData
        // The pack preview's own menu, reduced to its send actions: tapping outside cancels.
        let sendItem: ContextMenuItem = .action(ContextMenuActionItem(text: presentationData.strings.StickerPack_Send, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Resend"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            completion()
        }))
        var menu: [ContextMenuItem] = [sendItem]
        // The pack preview's Send Without Sound and Schedule, where the chat allows them: each sends the sticker again
        // with that option, past this confirmation.
        if let resend, case let .peer(peerId) = self.chatLocation, peerId != self.context.account.peerId, peerId.namespace != Namespaces.Peer.SecretChat, self.presentationInterfaceState.subject != .scheduledMessages {
            menu.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_SendMessage_SendSilently, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Menu/SilentIcon"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                resend(true, false)
            })))
            if self.presentationInterfaceState.sendPaidMessageStars == nil {
                menu.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_SendMessage_ScheduleMessage, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Menu/ScheduleIcon"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    resend(false, true)
                })))
            }
        }
        let peekController = makePeekController(
            presentationData: presentationData,
            content: StickerPreviewPeekContent(
                context: self.context,
                theme: presentationData.theme,
                strings: presentationData.strings,
                item: .pack(file),
                isCreating: false,
                menu: menu,
                openPremiumIntro: {}
            ),
            sourceView: {
                return nil
            },
            activateImmediately: true
        )
        self.patchgramSendConfirmation = peekController
        self.view.window?.endEditing(true)
        self.presentInGlobalOverlay(peekController)
    }
}
