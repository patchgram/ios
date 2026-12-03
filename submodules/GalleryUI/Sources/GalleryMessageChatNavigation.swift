import Foundation
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext

/// Opens the chat at a message shown in the gallery, for "View in Chat" and "Reply".
///
/// A forum opened as a peer is its topic list, not a chat, so a message in a forum opens the
/// topic it is in. The shared-media gallery of a forum's or a topic's profile ends here.
func galleryNavigateToMessageInChat(context: AccountContext, navigationController: NavigationController, peer: EnginePeer, message: EngineRawMessage, innerSubject: EngineMessageReplyInnerSubject?, setupReply: Bool) {
    if case let .channel(channel) = peer, channel.flags.contains(.isForum), let threadId = message.threadId {
        if !setupReply {
            // The same path the profile's own "View in Chat" takes for a forum topic.
            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: channel.id, threadId: threadId, messageId: message.id, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .default, animated: true).startStandalone()
            return
        }
        let _ = (context.engine.messages.fetchChannelReplyThreadMessage(messageId: EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId)), atMessageId: message.id.id)
        |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] thread in
            guard let navigationController else {
                return
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .replyThread(thread), subject: .message(id: .id(message.id), highlight: ChatControllerSubject.MessageHighlight(quote: nil, subject: innerSubject), timecode: nil, setupReply: true)))
        })
        return
    }
    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: .message(id: .id(message.id), highlight: ChatControllerSubject.MessageHighlight(quote: nil, subject: innerSubject), timecode: nil, setupReply: setupReply)))
}
