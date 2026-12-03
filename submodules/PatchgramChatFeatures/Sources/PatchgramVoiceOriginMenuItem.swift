import Foundation
import AccountContext
import ContextUI
import SwiftSignalKit
import TelegramCore
import PatchgramDesignCore

/// "Show voice origin" covers both kinds of recorded message: a voice message is read from its Ogg
/// Opus vendor string, a round video from its MP4 container (`PatchgramRoundVideoOrigin`).
public func patchgramVoiceOriginMenuItems(context: AccountContext, message: EngineRawMessage) -> Signal<[ContextMenuItem], NoError> {
    guard PatchgramRuntime.showVoiceOrigin, let file = message.media.compactMap({ $0 as? TelegramMediaFile }).first(where: { $0.isVoice || $0.isInstantVideo }) else {
        return .single([])
    }
    let isRoundVideo = !file.isVoice
    // Emit immediately so loading a voice never holds up the message's actions. The subscription
    // belongs to the menu: dismissing it cancels both the fetch and the resource observation.
    let details = Signal<[ContextMenuItem], NoError> { subscriber in
        let fetch = context.engine.resources.fetch(reference: .media(media: .message(message: MessageReference(message), media: file), resource: file.resource), userLocation: .peer(message.id.peerId), userContentType: MediaResourceUserContentType(file: file)).start()
        let data = (context.engine.resources.data(resource: EngineMediaResource(file.resource))
        |> filter { $0.isComplete }
        |> take(1)
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { data in
            let origin: String?
            if isRoundVideo {
                origin = patchgramRoundVideoOriginTitle(path: data.path, fileName: file.fileName)
            } else {
                origin = PatchgramVoiceOrigin.readVendor(path: data.path).map { patchgramLocalized(PatchgramVoiceOrigin.title(vendor: $0)) }
            }
            guard var title = origin else {
                subscriber.putNext([])
                subscriber.putCompletion()
                return
            }
            if let resource = file.resource as? CloudDocumentMediaResource {
                title = "DC \(resource.datacenterId) • \(title)"
            }
            let noAction: ((ContextMenuActionItem.Action) -> Void)? = nil
            subscriber.putNext([
                .separator,
                .action(ContextMenuActionItem(text: title, textLayout: .multiline, textFont: .small, icon: { _ in nil }, action: noAction))
            ])
            subscriber.putCompletion()
        })
        return ActionDisposable {
            fetch.dispose()
            data.dispose()
        }
    }
    return .single([]) |> then(details)
}

/// The container decides (`PatchgramRoundVideoOrigin.classify(_:)`); the file name, the exteraGram
/// heuristic (`video.mp4` iOS, `round_*.mp4` Desktop, none Android), answers when the container
/// names no known recorder, and is shown beside it when the two disagree: a client that sets one
/// and not the other has been made to look like something it is not. nil (no row) when the file is
/// not a readable MP4 and its name says nothing either.
private func patchgramRoundVideoOriginTitle(path: String, fileName: String?) -> String? {
    let byName = PatchgramRoundVideoOrigin.classify(fileName: fileName)
    guard let fingerprint = PatchgramRoundVideoOrigin.readFingerprint(path: path) else {
        return byName.map { patchgramLocalized($0.title) }
    }
    // The client name only: the muxer's version (`Lavf…`) is not shown.
    let byContainer = PatchgramRoundVideoOrigin.classify(fingerprint)
    if byContainer == .unrecognized, let byName {
        return patchgramLocalized(byName.title)
    }
    if let byName, byName.title != byContainer.title {
        return patchgramLocalized(byContainer.title) + " • " + patchgramLocalizedFormat("file name: %@", patchgramLocalized(byName.title))
    }
    return patchgramLocalized(byContainer.title)
}
