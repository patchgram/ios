import Foundation
import UIKit
import Display
import AccountContext
import AlertComponent
import PatchgramLegacyUI
import OverlayStatusController
import Postbox
// The `theme:`-based OverlayStatusController initialiser used below lives here, not in the
// OverlayStatusController module itself.
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UndoUI

/// A message this account already deleted is kept in the database by "Save deleted messages", marked
/// rather than removed. It is gone on the server, so deleting it again does nothing but inflate the
/// count -- which is what made the toast report the same handful of messages on every run.
private func patchgramIsAlreadyDeleted(_ message: Message) -> Bool {
    return message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute })
}

/// Ids of messages this account sent, taken from the local database rather than from the server.
///
/// This is the only source that recognises a message sent as the group: the author of an anonymous
/// post is the group, and the server's outgoing flag cannot be relied on to say who sent it. What
/// the account sent from this install is recorded locally as outgoing when it was sent, and that
/// record survives -- so it, and not the author, is what identifies our own anonymous messages.
private func patchgramLocallySentMessageIds(context: AccountContext, peerId: EnginePeer.Id) -> Signal<[EngineMessage.Id], NoError> {
    return context.account.postbox.transaction { transaction -> [EngineMessage.Id] in
        var ids: [EngineMessage.Id] = []
        transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud) { message in
            if !message.flags.contains(.Incoming) && !patchgramIsAlreadyDeleted(message) {
                ids.append(message.id)
            }
            return true
        }
        return ids
    }
}

/// Every message the given peer authored in `peerId`, walked to the end of the search.
private func patchgramAuthoredMessages(context: AccountContext, peerId: EnginePeer.Id, fromId: EnginePeer.Id) -> Signal<[Message], NoError> {
    func page(state: SearchMessagesState?, previousCount: Int) -> Signal<[Message], NoError> {
        return context.engine.messages.searchMessages(
            location: .peer(peerId: peerId, fromId: fromId, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil),
            query: "",
            state: state,
            limit: 100
        )
        |> mapToSignal { result, updatedState -> Signal<[Message], NoError> in
            // The search accumulates into the state it hands back, so each page already carries
            // everything found so far. A page that adds nothing is the end even when `completed`
            // says otherwise -- without that second condition a server repeating a page loops here
            // forever.
            if result.completed || result.messages.count <= previousCount {
                return .single(result.messages)
            }
            return page(state: updatedState, previousCount: result.messages.count)
        }
    }
    return page(state: nil, previousCount: 0)
}

private func patchgramCommitClearSelfMessages(context: AccountContext, peerId: EnginePeer.Id, canPostAnonymously: Bool, controller: ViewController) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }

    // Collecting the messages is a walk through server-side search, so it can take a while on a long
    // history. The loader has to be escapable while that runs -- the deletion itself is already
    // committed locally by the time anything can go wrong, so cancelling only stops the waiting.
    let disposable = MetaDisposable()
    var dismissStatus: (() -> Void)?
    let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
        disposable.dispose()
        dismissStatus?()
    }))
    dismissStatus = { [weak statusController] in
        statusController?.dismiss()
    }
    controller.present(statusController, in: .window(.root))

    // What the account sent from this device, whoever it was sent as. This is what finds the
    // anonymous messages.
    let localMessageIds = patchgramLocallySentMessageIds(context: context, peerId: peerId)

    // Takeout is the primary source for history this device never had. If initialization or any
    // page fails, keep every successful page and merge it with the existing ordinary search.
    // Nothing is deleted until all collection passes have completed.
    let ownMessageIds = context.engine.messages.patchgramTakeoutSelfMessageIds(peerId: peerId)
    |> `catch` { error -> Signal<[EngineMessage.Id], NoError> in
        let collectedIds: [EngineMessage.Id]
        switch error {
        case let .unavailable(ids):
            collectedIds = ids
        }
        return patchgramAuthoredMessages(context: context, peerId: peerId, fromId: context.account.peerId)
        |> map { messages in
            return collectedIds + messages.filter { !patchgramIsAlreadyDeleted($0) }.map { $0.id }
        }
    }

    // The same for messages sent as the group, where the search can only be narrowed to the group as
    // author -- every anonymous admin posts under it. The outgoing flag is what separates ours from
    // theirs, and it errs the safe way: a server that does not set it for anonymous posts costs us
    // this pass, but never puts another admin's message on the list.
    let anonymousMessages: Signal<[Message], NoError>
    if canPostAnonymously {
        anonymousMessages = patchgramAuthoredMessages(context: context, peerId: peerId, fromId: peerId)
        |> map { messages -> [Message] in
            return messages.filter { message in
                return message.author?.id == peerId && !message.flags.contains(.Incoming) && !patchgramIsAlreadyDeleted(message)
            }
        }
    } else {
        anonymousMessages = .single([])
    }

    disposable.set((combineLatest(localMessageIds, ownMessageIds, anonymousMessages)
    |> mapToSignal { local, own, anonymous -> Signal<[EngineMessage.Id], NoError> in
        return context.account.postbox.transaction { transaction -> [EngineMessage.Id] in
            var ids: [EngineMessage.Id] = []
            var seenIds = Set<EngineMessage.Id>()
            for id in local + own + anonymous.map({ $0.id }) {
                if seenIds.insert(id).inserted {
                    // Takeout IDs bypass message rendering, so consult preserved local tombstones
                    // here too. Also recheck the local pass after the potentially long fetch.
                    if let message = transaction.getMessage(id), patchgramIsAlreadyDeleted(message) {
                        continue
                    }
                    ids.append(id)
                }
            }
            return ids
        }
    }
    |> mapToSignal { ids -> Signal<Int, NoError> in
        if ids.isEmpty {
            return .single(0)
        }
        // The deletion signal ends without ever emitting a value -- it only produces one for
        // ephemeral messages, which ordinary group messages are not. Report the count once it
        // completes, or the loader waits for a value that never arrives while the messages are
        // already gone.
        return context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone)
        |> mapToSignal { _ -> Signal<Int, NoError> in
            return .complete()
        }
        |> then(.single(ids.count))
    }
    // Not `startStrict`: the disposable this hands back lives in the loader's cancel closure and is
    // released, undisposed, the moment the loader goes away on success. A strict disposable asserts
    // when that happens, which killed the app right after the messages were deleted.
    |> deliverOnMainQueue).startStandalone(next: { [weak controller] count in
        dismissStatus?()

        guard let controller else {
            return
        }
        let text: String
        switch count {
        case 0:
            text = patchgramLocalized("No messages of yours were found in this group.")
        case 1:
            text = patchgramLocalized("1 message deleted.")
        default:
            text = patchgramLocalizedFormat("%@ messages deleted.", "\(count)")
        }
        controller.present(UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: text, timeout: nil, customUndoText: nil),
            elevatedLayout: false,
            animateInAsReplacement: false,
            action: { _ in return false }
        ), in: .current)
    }))
}

/// Asks first, then deletes every message the account sent in `peerId` for everyone. `canPostAnonymously`
/// is what makes the search look for messages sent as the group as well; only supergroups have those.
/// Shared by both profile designs (the classic screen's and Profile v2's More menu).
public func patchgramClearSelfMessages(context: AccountContext, peerId: EnginePeer.Id, canPostAnonymously: Bool, controller: ViewController) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let alertController = AlertScreen(
        context: context,
        title: patchgramLocalized("Clear Self Messages"),
        text: patchgramLocalized("Are you sure you want to delete all of your messages in this group? They will be deleted for everyone and cannot be restored."),
        actions: [
            AlertScreen.Action(title: presentationData.strings.Common_Delete, type: .destructive, action: { [weak controller] in
                guard let controller else {
                    return
                }
                patchgramCommitClearSelfMessages(context: context, peerId: peerId, canPostAnonymously: canPostAnonymously, controller: controller)
            }),
            AlertScreen.Action(title: presentationData.strings.Common_Cancel)
        ]
    )
    controller.present(alertController, in: .window(.root))
}
