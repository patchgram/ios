import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import Display
import ContextUI
import UndoUI
import AccountContext
import ChatMessageItemView
import ChatMessageItemCommon
import ChatControllerInteraction
import ChatPresentationInterfaceState
import PatchgramDesignCore
import PatchgramChatFeatures
import TextFormat

// Patchgram "Whois": the long-press menu for a bare IPv4 address, plus the shared WHOIS row that the
// ordinary link menu appends for a domain. The row mirrors how Telegram surfaces a bank card's
// issuer — a small, unobtrusive line under the regular actions — except that this one is tappable
// and posts the full lookup into the chat.
extension ChatControllerImpl {
    // The compact result row, or an empty list when the lookup produced nothing (unreachable
    // service, rate limit, or a host ip-api.com could not place). Failing silently is deliberate:
    // an error row in a link menu is noise.
    func patchgramWhoisContextMenuItems(_ info: PatchgramWhoisInfo?) -> [ContextMenuItem] {
        guard let info = info, let title = info.compactTitle else {
            return []
        }

        // The title is data, not a label, so it wraps rather than being ellipsized — a city and
        // country rarely fit the menu's width on one line.
        let textLayout: ContextMenuActionItemTextLayout
        if let subtitle = info.compactSubtitle {
            textLayout = .wrappingWithValue(subtitle)
        } else {
            textLayout = .twoLinesMax
        }

        return [
            .separator,
            .action(ContextMenuActionItem(text: title, textLayout: textLayout, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Globe"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)

                self?.patchgramSendWhoisReport(info)
            }))
        ]
    }

    // Posts the long form of the lookup as a message. When the chat cannot be written to (a channel
    // the user does not administer, a restricted group) the report is copied instead, so the row
    // still does something useful.
    private func patchgramSendWhoisReport(_ info: PatchgramWhoisInfo) {
        let report = patchgramWhoisReport(info)

        guard canSendMessagesToChat(self.presentationInterfaceState) else {
            UIPasteboard.general.string = report.text
            self.present(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: self.presentationData.strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            return
        }

        var attributes: [EngineMessage.Attribute] = []
        if !report.entities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: report.entities))
        }
        // The report mentions hostnames; a link preview for one of them would dwarf the text.
        attributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))

        self.sendMessages([
            .message(
                text: report.text,
                attributes: attributes,
                inlineStickers: [:],
                mediaReference: nil,
                threadId: self.chatLocation.threadId,
                replyToMessageId: nil,
                replyToStoryId: nil,
                localGroupingKey: nil,
                correlationId: nil,
                bubbleUpEmojiOrStickersets: []
            )
        ], patchgramSkipLinkInterception: true)
    }

    func openIPAddressContextMenu(address: String, params: ChatControllerInteraction.LongTapParams) -> Void {
        guard let contentNode = params.contentNode else {
            return
        }

        let recognizer: TapLongTapOrDoubleTapGestureRecognizer? = params.gesture
        let gesture: ContextGesture? = nil

        let source: ContextContentSource = .extracted(ChatMessageLinkContextExtractedContentSource(chatNode: self.chatDisplayNode, contentNode: contentNode))

        // The menu is presented right away with the copy action and grows the WHOIS row once the
        // lookup lands, rather than making the user wait on a network round-trip for the menu.
        let whoisSignal: Signal<PatchgramWhoisInfo?, NoError> = Signal<PatchgramWhoisInfo?, NoError>.single(nil)
        |> then(PatchgramWhois.lookup(host: address))

        let itemsSignal = whoisSignal
        |> deliverOnMainQueue
        |> map { [weak self] info -> ContextController.Items in
            guard let self else {
                return ContextController.Items(content: .list([]))
            }

            var items: [ContextMenuItem] = []
            items.append(
                .action(ContextMenuActionItem(text: patchgramLocalized("Copy IP address"), icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, f in
                    f(.default)

                    guard let self else {
                        return
                    }
                    UIPasteboard.general.string = address
                    self.present(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: self.presentationData.strings.Conversation_TextCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                }))
            )
            items.append(contentsOf: self.patchgramWhoisContextMenuItems(info))

            return ContextController.Items(content: .list(items))
        }

        self.canReadHistory.set(false)

        let controller = makeContextController(presentationData: self.presentationData, source: source, items: itemsSignal, recognizer: recognizer, gesture: gesture, disableScreenshots: false)
        controller.dismissed = { [weak self] in
            self?.canReadHistory.set(true)
        }

        self.window?.presentInGlobalOverlay(controller)
    }
}
