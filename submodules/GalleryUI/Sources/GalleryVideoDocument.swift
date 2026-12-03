import Foundation
import AVFoundation
import CoreMedia
import SwiftSignalKit
import TelegramCore
import AccountContext

/// Patchgram "Video files in gallery": a video sent as a file (mp4, mov, m4v) opens in the gallery's video player,
/// where a swipe closes it, instead of the system's QuickLook viewer.
///
/// Such a file carries no video attribute — the server sends neither its frame size nor its duration — and the
/// gallery lays a video out by them. It is only opened once it is on disk, though, so both are read from the file
/// itself, and the gallery is handed a copy of the file with a video attribute. Anything without a video track
/// (an audio-only mp4, a damaged file) keeps opening in QuickLook.

private let videoDocumentExtensions: Set<String> = ["mp4", "mov", "m4v"]
private let videoDocumentMimeTypes: Set<String> = ["video/mp4", "video/mpeg4", "video/quicktime", "video/mov", "video/x-m4v"]

/// Whether `file` is a video sent as a file that the gallery's player can show: a file without a video attribute,
/// typed or named as an mp4-family video.
public func galleryIsVideoDocument(mimeType: String, fileName: String?, isVideo: Bool) -> Bool {
    if isVideo {
        return false
    }
    if videoDocumentMimeTypes.contains(mimeType.lowercased()) {
        return true
    }
    if let fileName {
        return videoDocumentExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }
    return false
}

private struct GalleryVideoDocumentMetadata {
    let size: PixelDimensions
    let duration: Double
}

/// Read once per file: a probe opens the file's container, which is not free on the main queue.
private let videoDocumentMetadataCache = Atomic<[EngineMedia.Id: GalleryVideoDocumentMetadata?]>(value: [:])

private func probeVideoDocument(path: String, fileName: String?) -> GalleryVideoDocumentMetadata? {
    // A media box file has no extension, and AVFoundation picks the container by it, so the probe goes through a
    // hard link named like the file.
    var ext = ((fileName ?? "") as NSString).pathExtension.lowercased()
    if !videoDocumentExtensions.contains(ext) {
        ext = "mp4"
    }
    let link = EngineTempBox.shared.file(path: path, fileName: "video.\(ext)")
    defer {
        EngineTempBox.shared.dispose(link)
    }

    let asset = AVURLAsset(url: URL(fileURLWithPath: link.path))
    guard let track = asset.tracks(withMediaType: .video).first else {
        return nil
    }
    let transformed = track.naturalSize.applying(track.preferredTransform)
    let width = Int32(abs(transformed.width).rounded())
    let height = Int32(abs(transformed.height).rounded())
    if width <= 0 || height <= 0 {
        return nil
    }
    var duration = CMTimeGetSeconds(asset.duration)
    if !duration.isFinite || duration < 0.0 {
        duration = 0.0
    }
    return GalleryVideoDocumentMetadata(size: PixelDimensions(width: width, height: height), duration: duration)
}

/// `file` as the gallery's video player shows it — with a video attribute read from the downloaded file — when it is
/// a video sent as a file, the setting is on, and the file is on disk; otherwise nil, and the file opens as before.
public func galleryPlayableVideoDocument(_ file: TelegramMediaFile, context: AccountContext) -> TelegramMediaFile? {
    guard PatchgramRuntime.openVideoFilesInGallery else {
        return nil
    }
    guard galleryIsVideoDocument(mimeType: file.mimeType, fileName: file.fileName, isVideo: file.isVideo) else {
        return nil
    }
    guard let path = context.engine.resources.completedResourcePath(id: EngineMediaResource.Id(file.resource.id)) else {
        return nil
    }

    let metadata: GalleryVideoDocumentMetadata?
    if let cached = videoDocumentMetadataCache.with({ $0[file.fileId] }) {
        metadata = cached
    } else {
        metadata = probeVideoDocument(path: path, fileName: file.fileName)
        let _ = videoDocumentMetadataCache.modify { cache in
            var cache = cache
            cache[file.fileId] = .some(metadata)
            return cache
        }
    }
    guard let metadata else {
        return nil
    }

    var attributes = file.attributes
    attributes.append(.Video(duration: metadata.duration, size: metadata.size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
    return file.withUpdatedAttributes(attributes)
}
