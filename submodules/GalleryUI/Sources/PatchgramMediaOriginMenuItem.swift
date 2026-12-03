import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import AccountContext
import ContextUI
import TelegramPresentationData
import PatchgramMediaOrigin
import PatchgramDesignCore

// Patchgram: the trailing "which client produced this" rows of the gallery's more menu. Both gallery
// items call this rather than each growing a copy — they carry the same menu-building shape and have
// diverged over a shared branch before.
//
// A photo is read directly. A video has no signature of its own: every entry in the table is a JPEG
// header and a container has none. What a video does carry is a cover produced by the sender's
// client and written by the sender's JPEG encoder, so the row reads that and says so in its wording
// rather than implying it inspected the video itself.
// The datacentre a cloud resource lives on. `TelegramCloudMediaResource`, which declares this
// uniformly, is internal to TelegramCore, so the concrete types are matched instead — a photo
// representation and a video's cover are the two that reach here.
private func patchgramResourceDatacenterId(_ resource: MediaResource) -> Int? {
    if let resource = resource as? CloudPhotoSizeMediaResource {
        return resource.datacenterId
    } else if let resource = resource as? CloudDocumentSizeMediaResource {
        return resource.datacenterId
    } else if let resource = resource as? CloudDocumentMediaResource {
        return resource.datacenterId
    } else if let resource = resource as? CloudFileMediaResource {
        return resource.datacenterId
    } else if let resource = resource as? CloudPeerPhotoSizeMediaResource {
        return resource.datacenterId
    }
    return nil
}

func patchgramMediaOriginMenuItems(context: AccountContext, message: Message?, mediaSubject: GalleryMediaSubject? = nil) -> Signal<[ContextMenuItem], NoError> {
    // Returning no items rather than an empty row takes the separator with them.
    guard PatchgramRuntime.showMediaOrigin else {
        return .single([])
    }
    guard let message else {
        return .single([])
    }

    guard let (media, _) = selectedMediaAndMediaImageForMessage(message: message, mediaSubject: mediaSubject) else {
        return .single([])
    }
    let resource: MediaResource?
    if let image = media as? TelegramMediaImage {
        // Read the largest photo's JPEG header for the best chance of retaining the sender's
        // encoder. The gallery may display a smaller or progressive representation, so fetch this
        // resource explicitly instead of waiting for the gallery's fetch to complete it.
        resource = largestImageRepresentation(image.representations)?.resource
    } else if let file = media as? TelegramMediaFile {
        // JPEG documents retain their original header; video origin reads the JPEG cover.
        resource = file.mimeType == "image/jpeg"
            ? file.resource
            : largestImageRepresentation(file.previewRepresentations)?.resource
    } else {
        resource = nil
    }
    guard let resource else {
        return .single([])
    }

    let reference = AnyMediaReference.message(message: MessageReference(message), media: media).resourceReference(resource)
    return patchgramMediaOriginMenuItems(context: context, resource: EngineMediaResource(resource), reference: reference, userLocation: .peer(message.id.peerId))
}

private func patchgramMediaOriginDetails(resource: MediaResource, client: String?) -> [ContextMenuItem] {
    let datacenterId = patchgramResourceDatacenterId(resource)
    let text: String
    if let client {
        if let datacenterId {
            text = "DC \(datacenterId) • \(client)"
        } else {
            text = client
        }
    } else if let datacenterId {
        // The DC is known before the image has downloaded; do not pretend the client is known.
        text = "DC \(datacenterId)"
    } else {
        text = patchgramLocalized("Unknown")
    }
    let noAction: ((ContextMenuActionItem.Action) -> Void)? = nil
    return [
        .separator,
        .action(ContextMenuActionItem(text: text, textLayout: .multiline, textFont: .small, icon: { _ in nil }, action: noAction))
    ]
}

private func patchgramMediaOriginClient(path: String) -> String? {
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { handle.closeFile() }
    let prefix = handle.readData(ofLength: PatchgramMediaOrigin.requiredCommentPrefixLength)
    if let comment = PatchgramMediaOrigin.comment(prefix: prefix), !comment.isEmpty {
        return comment
    }
    switch PatchgramMediaOrigin.match(prefix: prefix) {
    case let .client(value): return value
    case .unrecognized: return patchgramLocalized("Unknown")
    case .undetermined: return nil
    }
}

/// Origin details for an image resource. A gallery may fetch another representation, so a message
/// reference lets this reader fetch the exact resource whose header it inspects.
public func patchgramMediaOriginMenuItems(context: AccountContext, resource: EngineMediaResource) -> Signal<[ContextMenuItem], NoError> {
    return patchgramMediaOriginMenuItems(context: context, resource: resource, reference: nil, userLocation: .other)
}

private func patchgramMediaOriginMenuItems(context: AccountContext, resource: EngineMediaResource, reference: MediaResourceReference?, userLocation: MediaResourceUserLocation) -> Signal<[ContextMenuItem], NoError> {
    guard PatchgramRuntime.showMediaOrigin else { return .single([]) }
    let rawResource = resource._asResource()
    let items = Signal<[ContextMenuItem], NoError> { subscriber in
        let fetchDisposable = reference.flatMap { reference in
            context.engine.resources.fetch(reference: reference, userLocation: userLocation, userContentType: .image).start(error: { _ in
                subscriber.putNext(patchgramMediaOriginDetails(resource: rawResource, client: patchgramLocalized("Unknown")))
            })
        }
        let dataDisposable = (context.engine.resources.data(resource: resource, attemptSynchronously: true)
        |> filter { $0.isComplete }
        |> take(1)
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { data in
            let client = patchgramMediaOriginClient(path: data.path) ?? patchgramLocalized("Unknown")
            subscriber.putNext(patchgramMediaOriginDetails(resource: rawResource, client: client))
            subscriber.putCompletion()
        })
        return ActionDisposable {
            dataDisposable.dispose()
            fetchDisposable?.dispose()
        }
    }
    // Keep the DC-only row while a referenced resource is fetching. Without a reference there is
    // no fetch to wait for, so the client is already undetermined.
    let initialClient = reference == nil ? patchgramLocalized("Unknown") : nil
    return .single(patchgramMediaOriginDetails(resource: rawResource, client: initialClient))
    |> then(items |> deliverOnMainQueue)
}

/// Avatar menus own their fetch, including reference renewal, instead of relying on the pager's
/// preview fetch. Unsupported or rewritten image headers retain a visible Unknown origin row.
public func patchgramAvatarMediaOriginMenuItems(context: AccountContext, reference: MediaResourceReference) -> Signal<[ContextMenuItem], NoError> {
    guard PatchgramRuntime.showMediaOrigin else { return .single([]) }
    let resource = reference.resource
    let details = Signal<[ContextMenuItem], NoError> { subscriber in
        let dataDisposable = (context.engine.resources.data(resource: EngineMediaResource(resource), attemptSynchronously: true)
        |> filter { $0.isComplete }
        |> take(1)
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { data in
            let client = patchgramMediaOriginClient(path: data.path) ?? patchgramLocalized("Unknown")
            subscriber.putNext(patchgramMediaOriginDetails(resource: resource, client: client))
            subscriber.putCompletion()
        })
        let fetchDisposable = context.engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .avatar).start(error: { _ in
            subscriber.putNext(patchgramMediaOriginDetails(resource: resource, client: patchgramLocalized("Unknown")))
            subscriber.putCompletion()
        })
        return ActionDisposable {
            dataDisposable.dispose()
            fetchDisposable.dispose()
        }
    }
    return .single(patchgramMediaOriginDetails(resource: resource, client: nil))
    |> then(details |> deliverOnMainQueue)
}
