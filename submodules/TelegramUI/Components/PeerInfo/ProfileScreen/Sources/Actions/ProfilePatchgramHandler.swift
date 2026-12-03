import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import UndoUI
import PresentationDataUtils
import ChatControllerInteraction
import PeerInfoUI
import PeerInfoVisualMediaPaneNode
import ProfileModel
import PatchgramLegacyUI
import PatchgramPeerInfoUI
import PatchgramSettingsUI

/// Patchgram: the fork's own flows on Profile v2, ported from the classic screen (`PeerInfoScreenPerformButtonAction`,
/// `PeerInfoScreenOpenUsername`, `PeerInfoScreen`). Registered first, so it also sees the stock actions the fork changes:
/// "Paid Visuals — Gifts" swallows every Send a Gift, and a user's Message opens the chat in the account on screen when
/// the profile came from a linked chat (Chat Links).
final class ProfilePatchgramHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case let .patchgram(patchgramAction):
            self.perform(patchgramAction, source: source)
            return true
        case .sendGift:
            // "Paid Visuals — Gifts": suppress every "Send a gift" entry point (the classic `openPremiumGift`).
            return PatchgramRuntime.disablePaidVisualsGifts
        case .openChat:
            guard case .user = self.environment.userPeer else {
                return false
            }
            self.openPrivateChat()
            return true
        default:
            return false
        }
    }

    private func perform(_ action: ProfilePatchgramAction, source: ProfileActionSource) {
        let environment = self.environment
        let context = environment.context
        switch action {
        case let .copyValue(value):
            UIPasteboard.general.string = value
            environment.toast(.copy(text: environment.presentationData.strings.Conversation_TextCopied))
        case .toBeginning:
            guard let navigationController = environment.navigationController else {
                return
            }
            for viewController in navigationController.viewControllers.reversed() {
                if let chatController = viewController as? ChatControllerToBeginningProtocol, chatController.patchgramChatPeerId == environment.chatPeerId {
                    let _ = navigationController.popToViewController(viewController, animated: true)
                    chatController.patchgramScrollToStartOfHistory()
                    return
                }
            }
        case .openAdministrators:
            environment.push(channelAdminsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: environment.chatPeerId))
        case let .clearSelfMessages(canPostAnonymously):
            guard let controller = environment.viewController else {
                return
            }
            patchgramClearSelfMessages(context: context, peerId: environment.chatPeerId, canPostAnonymously: canPostAnonymously, controller: controller)
        case .deletedMessages:
            let _ = (context.engine.messages.patchgramSavedDeletedMessages(peerId: environment.chatPeerId, threadId: environment.threadId, limit: 500)
            |> deliverOnMainQueue).startStandalone(next: { [weak environment] messages in
                guard let environment else {
                    return
                }
                environment.push(patchgramDeletedMessagesController(context: context, messages: messages))
            })
        case .exportHistory:
            self.exportHistory()
        case .openVerificationInfo:
            environment.push(PatchgramVerificationInfoScreen(context: context))
        case .openGiftManager:
            (environment.paneContainer?.currentPane?.node as? PeerInfoGiftsPaneNode)?.openGiftManager()
        }
    }

    /// "Export … history": the export's settings sheet, then the export in the background with its toast, and the chat
    /// opened under it (the classic screen's More item).
    private func exportHistory() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.data?.peer, let exportPeerId = environment.controller?.chatLocation.peerId ?? environment.data?.peer?.id else {
            return
        }
        let presentationData = environment.presentationData
        let peerTitle = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
        // A forum exports its topics: the picker lists them, with the topic this profile was opened from (if any) selected.
        var exportForumPeerId: EnginePeer.Id?
        var exportInitialConfiguration = PatchgramChatExportConfiguration()
        if case let .channel(channel) = peer, channel.flags.contains(.isForum) {
            exportForumPeerId = exportPeerId
            if let threadId = environment.threadId {
                exportInitialConfiguration.topicIds = [threadId]
            }
        }
        let exportThreadId: Int64? = exportForumPeerId == nil ? environment.threadId : nil
        let exportController = patchgramChatExportSettingsController(context: context, forumPeerId: exportForumPeerId, initialConfiguration: exportInitialConfiguration, completion: { [weak environment] configuration in
            guard let environment else {
                return
            }
            let exportNavigationController = environment.navigationController
            PatchgramChatExportManager.shared.start(
                context: context,
                peerId: exportPeerId,
                threadId: exportThreadId,
                peerTitle: peerTitle,
                configuration: configuration,
                completion: { result in
                    guard let hostController = exportNavigationController?.topViewController as? ViewController else {
                        return
                    }
                    switch result {
                    case let .failure(error):
                        hostController.present(standardTextAlertController(
                            theme: AlertControllerTheme(presentationData: presentationData),
                            title: patchgramLocalized("Export failed"),
                            text: error.displayText,
                            actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]
                        ), in: .window(.root))
                    case let .success(outcome):
                        hostController.present(UndoOverlayController(
                            presentationData: presentationData,
                            content: .info(title: nil, text: patchgramLocalized("Chat exported"), timeout: 1_000_000.0, customUndoText: patchgramLocalized("Tap to view")),
                            elevatedLayout: false,
                            animateInAsReplacement: true,
                            action: { action in
                                guard action == .info || action == .undo else {
                                    return false
                                }
                                if let exportNavigationController {
                                    exportNavigationController.pushViewController(PatchgramExportedChatViewController(context: context, entry: outcome.entry))
                                    return true
                                }
                                return false
                            }
                        ), in: .window(.root))
                    }
                }
            )
            if let navigationController = environment.navigationController, let peer = environment.data?.peer {
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default))
            }
        })
        environment.viewController?.present(exportController, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
    }

    /// "Message" on a user's profile (the classic `patchgramOpenPrivateChat`). A profile reached from a linked chat runs
    /// in the chat's source account, which is not the one on screen; the private chat opens in the account on screen,
    /// found by id, then username, then phone. Only a user that account cannot reach opens in the source account.
    private func openPrivateChat() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer, let navigationController = environment.navigationController else {
            return
        }
        let openInContext: (AccountContext, EnginePeer) -> Void = { context, peer in
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default))
        }
        let _ = (context.sharedContext.activeAccountContexts
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { active in
            guard let primary = active.primary, primary.account.id != context.account.id else {
                openInContext(context, peer)
                return
            }
            let username = peer.addressName
            var phone: String?
            if case let .user(user) = peer {
                phone = user.phone
            }
            let byId: Signal<EnginePeer?, NoError> = primary.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id))
            let byUsername: Signal<EnginePeer?, NoError>
            if let username, !username.isEmpty {
                byUsername = primary.engine.peers.resolvePeerByName(name: username, referrer: nil)
                |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    guard case let .result(peer) = result else {
                        return .complete()
                    }
                    return .single(peer)
                }
                |> take(1)
            } else {
                byUsername = .single(nil)
            }
            let byPhone: Signal<EnginePeer?, NoError>
            if let phone, !phone.isEmpty {
                byPhone = primary.engine.peers.resolvePeerByPhone(phone: phone) |> take(1)
            } else {
                byPhone = .single(nil)
            }
            let resolved = byId
            |> mapToSignal { found -> Signal<EnginePeer?, NoError> in
                if let found {
                    return .single(found)
                }
                return byUsername
                |> mapToSignal { found -> Signal<EnginePeer?, NoError> in
                    if let found {
                        return .single(found)
                    }
                    return byPhone
                }
            }
            let _ = (resolved
            |> timeout(10.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue).startStandalone(next: { found in
                if let found, found.id == peer.id {
                    openInContext(primary, found)
                } else {
                    openInContext(context, peer)
                }
            })
        })
    }
}
