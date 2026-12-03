import Foundation
import AccountContext
import SwiftSignalKit
import TelegramCore

extension ChatControllerImpl {
    /// Records this chat in the Recent Chats history. Called when the chat appears and when it switches
    /// to another topic in place. Previews, scheduled/pinned lists, send-option previews and comment
    /// threads are not chats the user opened, so they are not recorded.
    func patchgramNoteRecentChatOpened() {
        guard case .standard(.default) = self.presentationInterfaceState.mode else {
            return
        }
        if let subject = self.subject {
            guard case .message = subject else {
                return
            }
        }
        let peerId: EnginePeer.Id
        let threadId: Int64?
        switch self.chatLocation {
        case let .peer(id):
            peerId = id
            threadId = nil
        case let .replyThread(message):
            guard message.isForumPost, message.threadId != EngineMessage.newTopicThreadId else {
                return
            }
            peerId = message.peerId
            threadId = message.threadId
        case .customChatContents:
            return
        }
        if peerId == self.context.account.peerId {
            return
        }
        let _ = self.context.engine.messages.patchgramNoteChatOpened(peerId: peerId, threadId: threadId).startStandalone()
    }
}
