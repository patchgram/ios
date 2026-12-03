import Foundation
import UIKit
import Display
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import ShareController
import OverlayStatusController
import PatchgramDesignCore

// Patchgram: shared actions for exported chat histories — build a .zip on demand and either hand it
// to the iOS share sheet ("Share") or to Telegram's share controller to send into a chat ("Send").

private func patchgramPrepareExportedChatZip(
    context: AccountContext,
    entry: PatchgramExportedChat,
    from: ViewController,
    completion: @escaping (URL) -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
    from.present(statusController, in: .window(.root))

    DispatchQueue.global(qos: .userInitiated).async {
        let url = PatchgramExportedChatsStore.shared.makeZip(for: entry)
        DispatchQueue.main.async {
            statusController.dismiss()
            guard let url else {
                from.present(textAlertController(
                    context: context,
                    title: nil,
                    text: patchgramLocalized("The archive could not be created. Please make sure the device has enough free space."),
                    actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]
                ), in: .window(.root))
                return
            }
            completion(url)
        }
    }
}

// Zips multiple exported chats (one loading overlay), returning each temp zip URL paired with its
// display file name. Used by the Exported chats multi-select Send/Export actions.
func patchgramPrepareExportedChatZips(context: AccountContext, entries: [PatchgramExportedChat], from: ViewController, completion: @escaping ([(url: URL, fileName: String)]) -> Void) {
    guard !entries.isEmpty else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
    from.present(statusController, in: .window(.root))

    DispatchQueue.global(qos: .userInitiated).async {
        var result: [(url: URL, fileName: String)] = []
        for entry in entries {
            if let url = PatchgramExportedChatsStore.shared.makeZip(for: entry) {
                result.append((url: url, fileName: PatchgramExportedChatsStore.shared.zipFileName(for: entry)))
            }
        }
        DispatchQueue.main.async {
            statusController.dismiss()
            completion(result)
        }
    }
}

func patchgramShareExportedChatFile(context: AccountContext, entry: PatchgramExportedChat, from: ViewController) {
    patchgramPrepareExportedChatZip(context: context, entry: entry, from: from, completion: { url in
        let activityController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let window = from.view.window {
            activityController.popoverPresentationController?.sourceView = window
            activityController.popoverPresentationController?.sourceRect = CGRect(
                origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0),
                size: CGSize(width: 1.0, height: 1.0)
            )
        }
        context.sharedContext.applicationBindings.presentNativeController(activityController)
    })
}

func patchgramSendExportedChatFile(context: AccountContext, entry: PatchgramExportedChat, from: ViewController) {
    patchgramPrepareExportedChatZip(context: context, entry: entry, from: from, completion: { url in
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let randomId = Int64.random(in: Int64.min ... Int64.max)
        let resource = LocalFileMediaResource(fileId: randomId, size: size)
        context.account.postbox.mediaBox.moveResourceData(resource.id, fromTempPath: url.path)
        let fileName = PatchgramExportedChatsStore.shared.zipFileName(for: entry)
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "application/zip",
            size: size,
            attributes: [.FileName(fileName: fileName)],
            alternativeRepresentations: []
        )
        let shareController = context.sharedContext.makeShareScreen(
            context: context,
            params: ShareControllerParams(
                subject: .media(.standalone(media: file), nil),
                updatedPresentationData: nil
            )
        )
        from.present(shareController, in: .window(.root))
    })
}
