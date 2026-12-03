import Foundation
import UIKit
import Display
import AppBundle
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AvatarNode
import ChatListUI
import UndoUI
import PresentationDataUtils
import ChatControllerInteraction
import PatchgramDesignCore
import PatchgramPeerInfoUI
import PatchgramSettingsUI

/// The chat's own menus that lived on PeerInfoScreenImpl: the back button's navigation-stack menu and Saved Messages'
/// view-as menu.
public enum PeerInfoChatMenus {
    public static func displayChatNavigationMenu(context: AccountContext, chatNavigationStack: [ChatNavigationStackItem], nextFolderId: Int32?, parentController: ViewController, backButtonView: UIView, navigationController: NavigationController, gesture: ContextGesture) {
        let peerMap = EngineDataMap(
            Set(chatNavigationStack.map(\.peerId)).map(TelegramEngine.EngineData.Item.Peer.Peer.init)
        )
        let threadDataMap = EngineDataMap(
            Set(chatNavigationStack.filter { $0.threadId != nil }).map { TelegramEngine.EngineData.Item.Peer.ThreadData(id: $0.peerId, threadId: $0.threadId!) }
        )
        let _ = (context.engine.data.get(
            peerMap,
            threadDataMap
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak parentController, weak backButtonView, weak navigationController] peerMap, threadDataMap in
            guard let parentController, let backButtonView else {
                return
            }
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            
            let avatarSize = CGSize(width: 28.0, height: 28.0)
            
            var items: [ContextMenuItem] = []
            
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Navigation_AllChats, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Chats"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                
                if let controller = navigationController?.viewControllers.first as? TabBarController, let chatListController = controller.currentController as? ChatListController {
                    chatListController.setInlineChatList(location: nil, animated: true)
                }
                navigationController?.popToRoot(animated: true)
            })))
            
            for item in chatNavigationStack {
                guard let maybeItemPeer = peerMap[item.peerId], let itemPeer = maybeItemPeer else {
                    continue
                }
                
                let title: String
                let iconSource: ContextMenuActionItemIconSource?
                if let threadId = item.threadId {
                    guard let maybeThreadData = threadDataMap[TelegramEngine.EngineData.Item.Peer.ThreadData.Key(id: item.peerId, threadId: threadId)], let threadData = maybeThreadData else {
                        continue
                    }
                    title = threadData.info.title
                    iconSource = nil
                } else {
                    if itemPeer.id == context.account.peerId {
                        title = presentationData.strings.DialogList_SavedMessages
                        iconSource = nil
                    } else {
                        title = itemPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        iconSource = ContextMenuActionItemIconSource(size: avatarSize, signal: peerAvatarCompleteImage(account: context.account, peer: itemPeer, size: avatarSize))
                    }
                }
                
                let isSavedMessages = itemPeer.id == context.account.peerId
                
                items.append(.action(ContextMenuActionItem(text: title, icon: { _ in
                    if isSavedMessages {
                        return generateAvatarImage(size: avatarSize, icon: savedMessagesIcon, iconScale: 0.5, color: .blue)
                    }
                    return nil
                }, iconSource: iconSource, action: { _, f in
                    f(.default)
                    
                    guard let navigationController = navigationController else {
                        return
                    }
                    
                    var updatedChatNavigationStack = chatNavigationStack
                    if let index = updatedChatNavigationStack.firstIndex(of: item) {
                        updatedChatNavigationStack.removeSubrange(0 ..< (index + 1))
                    }
                    
                    let navigateChatLocation: NavigateToChatControllerParams.Location
                    if let threadId = item.threadId {
                        navigateChatLocation = .replyThread(ChatReplyThreadMessage(
                            peerId: item.peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false,maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
                        ))
                    } else {
                        navigateChatLocation = .peer(itemPeer)
                    }

                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: navigateChatLocation, useBackAnimation: true, animated: true, chatListFilter: nextFolderId, chatNavigationStack: updatedChatNavigationStack, completion: { _ in
                    }))
                })))
            }
            let contextController = makeContextController(presentationData: presentationData, source: .reference(PeerInfoControllerContextReferenceContentSource(controller: parentController, sourceView: backButtonView, insets: UIEdgeInsets(), contentInsets: UIEdgeInsets(top: 0.0, left: -15.0, bottom: 0.0, right: -15.0))), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            parentController.presentInGlobalOverlay(contextController)
        })
    }

    public static func openSavedMessagesMoreMenu(context: AccountContext, sourceController: ViewController, isViewingAsTopics: Bool, showViewModeActions: Bool = true, sourceView: UIView, gesture: ContextGesture?) {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOnMainQueue).startStandalone(next: { [sourceController] peer in
            guard let peer else {
                return
            }
            
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            
            var items: [ContextMenuItem] = []
            
            if showViewModeActions {
            items.append(.action(ContextMenuActionItem(text: strings.Chat_SavedMessagesModeMenu_ViewAsChats, icon: { theme in
                if !isViewingAsTopics {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: .clear)
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { [weak sourceController] _, a in
                a(.default)
                
                guard let sourceController = sourceController, let navigationController = sourceController.navigationController as? NavigationController else {
                    return
                }
                
                context.engine.peers.updateSavedMessagesViewAsTopics(value: true)
                
                if let infoController = navigationController.viewControllers.first(where: { c in
                    if let c = c as? PeerInfoScreen, case .peer(context.account.peerId) = c.chatLocation {
                        return true
                    }
                    return false
                }) {
                    let _ = navigationController.popToViewController(infoController, animated: false)
                } else {
                    // The chat is replaced once the profile is built.
                    Task { @MainActor [weak sourceController, weak navigationController] in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: sourceController, push: { infoController in
                            guard let sourceController, let navigationController else {
                                return
                            }
                            navigationController.replaceController(sourceController, with: infoController, animated: false)
                        })
                    }
                }
            })))
            items.append(.action(ContextMenuActionItem(text: strings.Chat_SavedMessagesModeMenu_ViewAsMessages, icon: { theme in
                if isViewingAsTopics {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: .clear)
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { [weak sourceController] _, a in
                a(.default)
                
                guard let sourceController = sourceController, let navigationController = sourceController.navigationController as? NavigationController else {
                    return
                }
                
                if let chatController = navigationController.viewControllers.first(where: { c in
                    if let c = c as? ChatController, case .peer(context.account.peerId) = c.chatLocation {
                        return true
                    }
                    return false
                }) {
                    let _ = navigationController.popToViewController(chatController, animated: false)
                } else {
                    let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: context.account.peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                    
                    navigationController.replaceController(sourceController, with: chatController, animated: false)
                }
                
                context.engine.peers.updateSavedMessagesViewAsTopics(value: false)
            })))
            }

            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("To Beginning"), icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "PatchgramUp"), color: theme.contextMenu.primaryColor)
            }, action: { [weak sourceController] _, f in
                f(.dismissWithoutContent)
                guard let sourceController, let navigationController = sourceController.navigationController as? NavigationController else {
                    return
                }
                for viewController in navigationController.viewControllers.reversed() {
                    if let chatController = viewController as? ChatControllerToBeginningProtocol,
                       chatController.patchgramChatPeerId == context.account.peerId {
                        let _ = navigationController.popToViewController(viewController, animated: true)
                        chatController.patchgramScrollToStartOfHistory()
                        return
                    }
                }
                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: context.account.peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                navigationController.replaceController(sourceController, with: chatController, animated: true)
            })))

            if PatchgramRuntime.chatExport {
                items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Export saved history"), icon: { theme in
                    return generateTintedImage(
                        image: UIImage(bundleImageName: "PatchgramChatExport"),
                        color: theme.contextMenu.primaryColor
                    )
                }, action: { [weak sourceController] _, f in
                    f(.dismissWithoutContent)

                    guard let sourceController else {
                        return
                    }
                    let exportContext = context
                    let exportPresentationData = context.sharedContext.currentPresentationData.with { $0 }
                    let exportNavigationController = sourceController.navigationController as? NavigationController
                    let exportController = patchgramChatExportSettingsController(context: exportContext, completion: { configuration in
                        PatchgramChatExportManager.shared.start(
                            context: exportContext,
                            peerId: exportContext.account.peerId,
                            threadId: nil,
                            peerTitle: exportPresentationData.strings.DialogList_SavedMessages,
                            configuration: configuration,
                            completion: { result in
                                let hostController: ViewController
                                if let exportNavigationController, let topViewController = exportNavigationController.topViewController as? ViewController {
                                    hostController = topViewController
                                } else {
                                    hostController = sourceController
                                }
                                switch result {
                                case let .failure(error):
                                    hostController.present(standardTextAlertController(
                                        theme: AlertControllerTheme(presentationData: exportPresentationData),
                                        title: patchgramLocalized("Export failed"),
                                        text: error.displayText,
                                        actions: [TextAlertAction(
                                            type: .defaultAction,
                                            title: exportPresentationData.strings.Common_OK,
                                            action: {}
                                        )]
                                    ), in: .window(.root))
                                case let .success(outcome):
                                    hostController.present(UndoOverlayController(
                                        presentationData: exportPresentationData,
                                        content: .info(
                                            title: nil,
                                            text: patchgramLocalized("Saved history exported"),
                                            timeout: 1_000_000.0,
                                            customUndoText: patchgramLocalized("Tap to view")
                                        ),
                                        elevatedLayout: false,
                                        animateInAsReplacement: true,
                                        action: { action in
                                            guard action == .info || action == .undo else {
                                                return false
                                            }
                                            if let exportNavigationController {
                                                exportNavigationController.pushViewController(PatchgramExportedChatViewController(context: exportContext, entry: outcome.entry))
                                                return true
                                            }
                                            return false
                                        }
                                    ), in: .window(.root))
                                }
                            }
                        )
                    })
                    sourceController.present(exportController, in: .window(.root))
                })))
            }
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let contextController = makeContextController(presentationData: presentationData, source: .reference(HeaderContextReferenceContentSource(controller: sourceController, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            sourceController.presentInGlobalOverlay(contextController)
        })
    }
}

public final class PeerInfoControllerContextReferenceContentSource: ContextReferenceContentSource {
    public let controller: ViewController
    public let sourceView: UIView
    public let insets: UIEdgeInsets
    public let contentInsets: UIEdgeInsets
    
    public init(controller: ViewController, sourceView: UIView, insets: UIEdgeInsets, contentInsets: UIEdgeInsets = UIEdgeInsets()) {
        self.controller = controller
        self.sourceView = sourceView
        self.insets = insets
        self.contentInsets = contentInsets
    }
    
    public func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds.inset(by: self.insets), insets: self.contentInsets)
    }
}

public final class HeaderContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView

    public init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    public func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
