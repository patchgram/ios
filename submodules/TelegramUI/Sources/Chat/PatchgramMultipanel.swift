import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import PatchgramPreferences
import ChatPresentationInterfaceState
import UndoUI
import StorageUsageScreen
import SettingsUI
import PatchgramChatFeatures

// Patchgram multipanel: which buttons a chat gets, what they do, and when the bar hides while the history
// scrolls. The bar itself is `PatchgramMultipanelPanelNode`; `ChatControllerNode` adds it to the header-panel
// stack, which is what moves the history's top inset with it.

/// The kind of chat the multipanel settings name, or nil where the bar never shows (previews, the pinned-messages
/// list, scheduled messages and other subjects, comment threads, channel direct messages, custom chat contents).
func patchgramMultipanelChatType(_ state: ChatPresentationInterfaceState) -> PatchgramMultipanelChatType? {
    guard case .standard(.default) = state.mode else {
        return nil
    }
    // A chat opened at a message is still the chat; every other subject is a list of its own.
    if let subject = state.subject {
        guard case .message = subject else {
            return nil
        }
    }
    guard let peer = state.renderedPeer?.peer else {
        return nil
    }
    switch state.chatLocation {
    case .peer:
        if let channel = peer as? TelegramChannel {
            if channel.isMonoForum {
                return nil
            }
            if case .broadcast = channel.info {
                return .channels
            }
            return .groups
        } else if peer is TelegramGroup {
            return .groups
        } else if let user = peer as? TelegramUser {
            return user.botInfo != nil ? .bots : .users
        } else if peer is TelegramSecretChat {
            return .users
        }
        return nil
    case let .replyThread(message):
        return message.isForumPost ? .topics : nil
    case .customChatContents:
        return nil
    }
}

/// The buttons the bar shows in this chat: the ones chosen for its kind of chat whose action is available here.
func patchgramMultipanelItems(state: ChatPresentationInterfaceState, settings: PatchgramMultipanelSettings) -> [PatchgramMultipanelItem] {
    guard let type = patchgramMultipanelChatType(state), let peer = state.renderedPeer?.peer else {
        return []
    }
    let isSavedMessages = peer.id == state.accountPeerId
    var items: [PatchgramMultipanelItem] = []
    for button in settings.buttons(for: type) {
        let isAvailable: Bool
        switch button {
        case .pinned:
            isAvailable = state.pinnedMessage != nil
        case .scrollToTop, .media, .clearCache, .search:
            isAvailable = true
        case .notifications:
            isAvailable = !isSavedMessages
        case .call:
            if let user = state.renderedPeer?.chatMainPeer as? TelegramUser, user.botInfo == nil, !isSavedMessages, !user.isDeleted {
                isAvailable = state.callsAvailable
            } else {
                isAvailable = false
            }
        case .recentActions:
            if let channel = peer as? TelegramChannel {
                isAvailable = channel.adminRights != nil || channel.flags.contains(.isCreator)
            } else {
                isAvailable = false
            }
        }
        if isAvailable {
            items.append(PatchgramMultipanelItem(button: button, isOn: button == .notifications && state.peerIsMuted))
        }
    }
    return items
}

/// Hides the bar while the history scrolls back towards older messages and brings it back when the scroll
/// reverses or stops, as the reference client does (a jump to the start of the chat hides it until it lands).
///
/// It reads the offset from the newest edge (`contentPositionChanged`), which the bar's own inset does not move.
/// The bar's inset can still nudge the list where the content has nowhere to go (at the oldest message), so
/// changes right after the bar appears or disappears are not read as scrolling: that would toggle it in a loop.
final class PatchgramMultipanelScrollState {
    private(set) var isHidden: Bool = false
    var updated: () -> Void = {}

    private var lastOffset: CGFloat?
    private var accumulatedDelta: CGFloat = 0.0
    private var suppressedUntil: Double = 0.0
    private var showTimer: SwiftSignalKit.Timer?
    private var showDeadline: Double = 0.0

    private static let threshold: CGFloat = 24.0
    private static let settleDelay: Double = 0.6
    private static let layoutSuppression: Double = 0.45

    deinit {
        self.showTimer?.invalidate()
    }

    func contentOffsetChanged(_ offset: ListViewVisibleContentOffset, isEnabled: Bool) {
        guard isEnabled else {
            self.reset()
            return
        }
        let isSuppressed = CACurrentMediaTime() < self.suppressedUntil
        switch offset {
        case let .known(value):
            if let lastOffset = self.lastOffset, !isSuppressed {
                let delta = value - lastOffset
                if delta > 0.0 {
                    self.accumulatedDelta = max(0.0, self.accumulatedDelta) + delta
                } else if delta < 0.0 {
                    self.accumulatedDelta = min(0.0, self.accumulatedDelta) + delta
                }
                // A growing offset moves away from the newest message: back through the history.
                if !self.isHidden && self.accumulatedDelta > PatchgramMultipanelScrollState.threshold && value > PatchgramMultipanelScrollState.threshold {
                    self.setHidden(true)
                } else if self.isHidden && self.accumulatedDelta < -PatchgramMultipanelScrollState.threshold {
                    self.setHidden(false)
                }
            }
            self.lastOffset = value
        case .unknown:
            // Far from the newest message the list cannot tell where it is; keep the state until it settles.
            self.lastOffset = nil
        case .none:
            self.lastOffset = nil
            if self.isHidden {
                self.setHidden(false)
            }
        }
        if self.isHidden {
            self.restartShowTimer()
        }
    }

    func reset() {
        self.lastOffset = nil
        self.accumulatedDelta = 0.0
        self.showTimer?.invalidate()
        self.showTimer = nil
        if self.isHidden {
            self.isHidden = false
        }
    }

    private func setHidden(_ isHidden: Bool) {
        self.isHidden = isHidden
        self.accumulatedDelta = 0.0
        self.suppressedUntil = CACurrentMediaTime() + PatchgramMultipanelScrollState.layoutSuppression
        if !isHidden {
            self.showTimer?.invalidate()
            self.showTimer = nil
        }
        self.updated()
    }

    // Called on every scroll frame while the panel is hidden. Recreating a timer each time cost a
    // dispatch source per frame; instead the deadline moves and one timer, when it fires, either shows
    // the panel or waits for the remainder.
    private func restartShowTimer() {
        self.showDeadline = CACurrentMediaTime() + PatchgramMultipanelScrollState.settleDelay
        if self.showTimer == nil {
            self.scheduleShowTimer(timeout: PatchgramMultipanelScrollState.settleDelay)
        }
    }

    private func scheduleShowTimer(timeout: Double) {
        let timer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.showTimer = nil
            guard self.isHidden else {
                return
            }
            let remaining = self.showDeadline - CACurrentMediaTime()
            if remaining > 0.01 {
                self.scheduleShowTimer(timeout: remaining)
            } else {
                self.setHidden(false)
            }
        }, queue: Queue.mainQueue())
        self.showTimer = timer
        timer.start()
    }
}

extension ChatControllerImpl {
    func patchgramPerformMultipanelAction(_ button: PatchgramMultipanelButton, sourceNode: ASDisplayNode) {
        let state = self.presentationInterfaceState
        switch button {
        case .pinned:
            guard let pinnedMessage = state.pinnedMessage else {
                return
            }
            self.openPinnedMessages(at: pinnedMessage.message.id)
        case .scrollToTop:
            self.scrollToStartOfHistory()
        case .notifications:
            guard let peerId = self.chatLocation.peerId else {
                return
            }
            let wasMuted = state.peerIsMuted
            let _ = self.context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self.chatLocation.threadId, muteInterval: wasMuted ? 0 : Int32.max).startStandalone()
            let iconColor: UIColor = .white
            let text = wasMuted ? self.presentationData.strings.PeerInfo_TooltipUnmuted : self.presentationData.strings.PeerInfo_TooltipMutedForever
            self.present(UndoOverlayController(presentationData: self.presentationData, content: .universal(animation: wasMuted ? "anim_profileunmute" : "anim_profilemute", scale: 0.075, colors: [
                "Middle.Group 1.Fill 1": iconColor,
                "Top.Group 1.Fill 1": iconColor,
                "Bottom.Group 1.Fill 1": iconColor,
                "EXAMPLE.Group 1.Fill 1": iconColor,
                "Line.Group 1.Stroke 1": iconColor
            ], title: nil, text: text, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
        case .media:
            guard let peer = state.renderedPeer?.peer else {
                return
            }
            // The profile opened on its media tab, from the newest item.
            let context = self.context
            let updatedPresentationData = self.updatedPresentationData
            Task { @MainActor [weak self] in
                if let controller = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: EnginePeer(peer), mode: .media(kind: .photoVideo, messageIndex: EngineMessage.Index.absoluteUpperBound()), avatarInitiallyExpanded: false, fromChat: true, requestsContext: nil) {
                    self?.push(controller)
                }
            }
        case .clearCache:
            guard let peer = state.renderedPeer?.peer else {
                return
            }
            // This chat's own storage screen: what it holds, by kind, each clearable.
            let controller = StorageUsageScreen(context: self.context, makeStorageUsageExceptionsScreen: { accountContext, category in
                return storageUsageExceptionsScreen(context: accountContext, category: category)
            }, peer: EnginePeer(peer))
            self.push(controller)
        case .search:
            self.interfaceInteraction?.beginMessageSearch(.everything, "")
        case .call:
            guard let user = state.renderedPeer?.chatMainPeer as? TelegramUser else {
                return
            }
            self.controllerInteraction?.callPeer(user.id, false)
        case .recentActions:
            guard let channel = state.renderedPeer?.peer as? TelegramChannel else {
                return
            }
            let controller = self.context.sharedContext.makeChatRecentActionsController(context: self.context, peer: EnginePeer(channel), adminPeerId: nil, starsState: nil)
            self.push(controller)
        }
    }
}
