#!/usr/bin/env python3
"""Run the production avatar date reconciliation with small model stand-ins."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/PeerAvatarGalleryUI/Sources/AvatarGalleryController.swift').read_text()
start = source.index('private func avatarGalleryEntriesWithUploadDates(')
end = source.index('\npublic func peerInfoProfilePhotos(', start)
helper = source[start:end]
harness = '''
import Foundation
struct MediaId: Equatable { let id: Int64 }
struct Image { let imageId: MediaId; let emojiMarkup: String? = nil }
struct TelegramPeerPhoto { let image: Image; let reference: Int? = nil; let date: Int32 }
final class CloudPeerPhotoSizeMediaResource { let photoId: Int64; init(_ id: Int64) { photoId = id } }
final class CloudPhotoSizeMediaResource { let photoId: Int64; init(_ id: Int64) { photoId = id } }
struct Representation { let resource: AnyObject }
struct ImageRepresentationWithReference { let representation: Representation }
enum AvatarGalleryEntry {
    case topImage([ImageRepresentationWithReference], [Int], String?, Int?, Data?, String?)
    case image(MediaId, Int?, [ImageRepresentationWithReference], [Int], String?, Int32?, Int?, Int?, Data?, String?, Bool, String?)
    var representations: [ImageRepresentationWithReference] {
        switch self {
        case let .topImage(r, _, _, _, _, _): return r
        case let .image(_, _, r, _, _, _, _, _, _, _, _, _): return r
        }
    }
    var date: Int32? {
        if case let .image(_, _, _, _, _, d, _, _, _, _, _, _) = self { return d }
        return nil
    }
}
''' + helper + '''
func rep(_ resource: AnyObject) -> [ImageRepresentationWithReference] {
    return [.init(representation: .init(resource: resource))]
}
func image(_ id: Int64, resource: Int64, date: Int32?, fallback: Bool = false) -> AvatarGalleryEntry {
    return .image(.init(id: id), nil, rep(CloudPhotoSizeMediaResource(resource)), [], "peer", date, nil, nil, nil, nil, fallback, nil)
}
let photos = [TelegramPeerPhoto(image: .init(imageId: .init(id: 10)), date: 1712345678), TelegramPeerPhoto(image: .init(imageId: .init(id: 20)), date: 1712345699)]
let top = AvatarGalleryEntry.topImage(rep(CloudPeerPhotoSizeMediaResource(10)), [], "peer", nil, nil, nil)
let cases: [(AvatarGalleryEntry, Int32?)] = [
    (top, 1712345678),
    (image(10, resource: 20, date: 0), 1712345699), // personal image, stale gallery id
    (image(20, resource: 20, date: 0, fallback: true), 1712345699),
    (image(10, resource: 10, date: nil), 1712345678), // current group photo, deleted service message
    (image(30, resource: 30, date: 1600000001), 1600000001), // older photo retains known date
    (image(10, resource: 30, date: nil), nil), // do not copy a date from a different resource
    (image(30, resource: 30, date: nil), nil)
]
for (entry, expected) in cases {
    precondition(avatarGalleryEntriesWithUploadDates([entry], photos: photos)[0].date == expected)
}
precondition(avatarGalleryEntriesWithUploadDates([top], photos: [])[0].date == nil)
print("PASS: 8 avatar date reconciliation cases")
'''
with tempfile.TemporaryDirectory(prefix='pg-avatar-date-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(harness)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], check=True)
    subprocess.run([str(path / 'test')], check=True)
