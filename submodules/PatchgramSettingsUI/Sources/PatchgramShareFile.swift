import Foundation
import Display
import Postbox
import TelegramCore
import AccountContext

// Sharing a file Patchgram produced — a crash log, a call recording — out of one of its own screens.
//
// The app's own share sheet, not the system one. These screens are presented modally, and a plain
// UIKit presentation from there lands in the wrong container: the system sheet came up as a card
// wedged into a corner. The app's sheet is a `ViewController` and goes out the same way as every
// other sheet here — and it offers the system sheet itself, behind its "Share" action, so nothing
// is lost by preferring it.
func patchgramShareLocalFile(
    context: AccountContext,
    url: URL,
    fileName: String,
    mimeType: String,
    from: ViewController
) {
    // The resource takes ownership of what it is given, so it gets a copy: the caller's file may be
    // the only readable copy of a recording, and one share must not consume it.
    let temporaryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("\(Int64.random(in: 0 ... Int64.max))-\(fileName)")
    guard (try? FileManager.default.copyItem(at: url, to: temporaryURL)) != nil else {
        return
    }

    let attributes = try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)
    let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    let randomId = Int64.random(in: Int64.min ... Int64.max)
    let resource = LocalFileMediaResource(fileId: randomId, size: size)
    context.account.postbox.mediaBox.moveResourceData(resource.id, fromTempPath: temporaryURL.path)

    let file = TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId),
        partialReference: nil,
        resource: resource,
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: mimeType,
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
}
