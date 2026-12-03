import Foundation
import SwiftSignalKit
import Postbox

// Patchgram: sharing a story sends `inputMediaStory(peer, id)` — a pointer the server resolves, and
// for a story posted with content protection the server refuses to resolve it. So "Save protected
// stories" cannot simply unhide the share button: it has to send something the server has no say
// over.
//
// This is the story-side twin of PatchgramForwardManager's re-upload for copy-protected messages:
// fetch the story's media, copy the cached bytes into a fresh local resource and hand back
// standalone media. What goes out is then an ordinary photo or video of the user's own, uploaded
// like anything else they send — no story reference, nothing for the server to refuse.
//
// The local resource is filled with `copyResourceData(..., synchronous: true)` from an already
// complete source, so the media handed to the caller is whole the moment it arrives: a half-written
// file would upload fine but render as a truncated image in the just-enqueued outgoing message.

public enum PatchgramStoryReuploadStatus {
    case progress(Float)
    case media(AnyMediaReference)
}

public func patchgramReuploadableStoryMedia(
    account: Account,
    peer: PeerReference,
    item: EngineStoryItem
) -> Signal<PatchgramStoryReuploadStatus, NoError> {
    let media = item.media._asMedia()

    let resource: TelegramMediaResource
    if let image = media as? TelegramMediaImage, let representation = largestImageRepresentation(image.representations) {
        resource = representation.resource
    } else if let file = media as? TelegramMediaFile {
        resource = file.resource
    } else {
        return .complete()
    }

    let mediaBox = account.postbox.mediaBox
    let mediaReference: AnyMediaReference = .story(peer: peer, id: item.id, media: media)

    return Signal { subscriber in
        let fetchDisposable = fetchedMediaResource(
            mediaBox: mediaBox,
            userLocation: .peer(peer.id),
            userContentType: .story,
            reference: mediaReference.resourceReference(resource),
            ranges: nil
        ).start()

        let statusDisposable = mediaBox.resourceStatus(resource).start(next: { status in
            switch status {
            case let .Fetching(_, value), let .Paused(value):
                subscriber.putNext(.progress(value))
            case .Local:
                subscriber.putNext(.progress(1.0))
            case .Remote:
                subscriber.putNext(.progress(0.0))
            }
        })

        let dataDisposable = (mediaBox.resourceData(resource)
        |> filter { $0.complete }
        |> take(1)).start(next: { data in
            if let reuploaded = patchgramReuploadedStoryMedia(media: media, size: data.size, sourceResource: resource, mediaBox: mediaBox) {
                subscriber.putNext(.media(.standalone(media: reuploaded)))
            }
            subscriber.putCompletion()
        })

        return ActionDisposable {
            fetchDisposable.dispose()
            statusDisposable.dispose()
            dataDisposable.dispose()
        }
    }
}

private func patchgramReuploadedStoryMedia(
    media: Media,
    size: Int64,
    sourceResource: TelegramMediaResource,
    mediaBox: MediaBox
) -> Media? {
    let randomId = Int64.random(in: Int64.min ... Int64.max)
    let resource = LocalFileMediaResource(fileId: randomId, size: size)
    mediaBox.copyResourceData(from: sourceResource.id, to: resource.id, synchronous: true)

    if let image = media as? TelegramMediaImage, let representation = largestImageRepresentation(image.representations) {
        return TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: randomId),
            representations: [TelegramMediaImageRepresentation(
                dimensions: representation.dimensions,
                resource: resource,
                progressiveSizes: [],
                immediateThumbnailData: nil,
                hasVideo: false,
                isPersonal: false
            )],
            immediateThumbnailData: image.immediateThumbnailData,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    } else if let file = media as? TelegramMediaFile {
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            videoCover: nil,
            immediateThumbnailData: file.immediateThumbnailData,
            mimeType: file.mimeType,
            size: size,
            attributes: file.attributes,
            alternativeRepresentations: []
        )
    }
    return nil
}
