import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import PatchgramDesignCore

// Patchgram: send one or more local files to a chat. Presents a peer picker, then enqueues each file as
// a document message to the chosen chat. The source files are copied into the media box, not moved.
func patchgramSendLocalFilesToChat(context: AccountContext, files: [(path: String, fileName: String, mimeType: String, caption: String?)], from: ViewController) {
    let files = files.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard !files.isEmpty else {
        return
    }
    let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled], hasContactSelector: true, title: patchgramLocalized("Send to...")))
    controller.peerSelected = { [weak controller] peer, threadId in
        var messages: [EnqueueMessage] = []
        for file in files {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            let randomId = Int64.random(in: Int64.min ... Int64.max)
            let resource = LocalFileMediaResource(fileId: randomId, size: size)
            context.account.postbox.mediaBox.copyResourceData(resource.id, fromTempPath: file.path)
            let media = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId),
                partialReference: nil,
                resource: resource,
                previewRepresentations: [],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: file.mimeType,
                size: size,
                attributes: [.FileName(fileName: file.fileName)],
                alternativeRepresentations: []
            )
            messages.append(.message(text: file.caption ?? "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: threadId, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
        }
        let _ = enqueueMessages(account: context.account, peerId: peer.id, messages: messages).start()
        controller?.dismiss()
    }
    (from.navigationController as? NavigationController)?.pushViewController(controller)
}
