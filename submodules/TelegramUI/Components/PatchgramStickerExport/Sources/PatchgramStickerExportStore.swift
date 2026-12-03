import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore

// Finished sticker exports, kept on disk so they can be opened again from Patchgram → Appearance →
// Stickers & Emojis & Keyboard → Sticker Downloads. Each export is one directory:
//
//   meta.json            the descriptor below
//   <fileName>           the produced file: one sticker, or the ZIP of a pack
//   thumb.png            the list thumbnail (the sticker, or the pack's first sticker)
//   previews/<id>.png    a small first frame of every exported sticker, for the detail grid
//
// Exports made before previews existed have neither; they still list and share, with a placeholder.

public struct PatchgramStickerExport: Equatable {
    public let id: String
    public let title: String
    public let fileName: String
    public let format: PatchgramStickerExportFormat
    public let itemCount: Int
    public let failedCount: Int
    public let size: Int64
    public let date: Int32
    public let directory: URL
    /// The pack the stickers come from, for "Show in Pack". Nil when the file named none.
    public let packReference: StickerPackReference?
    public let isEmoji: Bool
    /// Exported document ids in pack order; each has a preview under `previews/`.
    public let documentIds: [String]

    public var fileURL: URL {
        return self.directory.appendingPathComponent(self.fileName)
    }

    public var thumbnailURL: URL {
        return self.directory.appendingPathComponent("thumb.png")
    }

    public func previewURL(documentId: String) -> URL {
        return self.directory.appendingPathComponent("previews", isDirectory: true).appendingPathComponent("\(documentId).png")
    }

    public var isArchive: Bool {
        return (self.fileName as NSString).pathExtension.lowercased() == "zip"
    }
}

private struct PatchgramStickerExportMeta: Codable {
    let id: String
    let title: String
    let fileName: String
    let format: PatchgramStickerExportFormat
    let itemCount: Int
    let failedCount: Int
    let size: Int64
    let date: Int32
    let packReference: StickerPackReference?
    let isEmoji: Bool
    let documentIds: [String]

    init(id: String, title: String, fileName: String, format: PatchgramStickerExportFormat, itemCount: Int, failedCount: Int, size: Int64, date: Int32, packReference: StickerPackReference?, isEmoji: Bool, documentIds: [String]) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.format = format
        self.itemCount = itemCount
        self.failedCount = failedCount
        self.size = size
        self.date = date
        self.packReference = packReference
        self.isEmoji = isEmoji
        self.documentIds = documentIds
    }

    // The first builds wrote only the first eight keys.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.fileName = try container.decode(String.self, forKey: .fileName)
        self.format = try container.decode(PatchgramStickerExportFormat.self, forKey: .format)
        self.itemCount = try container.decode(Int.self, forKey: .itemCount)
        self.failedCount = try container.decode(Int.self, forKey: .failedCount)
        self.size = try container.decode(Int64.self, forKey: .size)
        self.date = try container.decode(Int32.self, forKey: .date)
        self.packReference = try? container.decodeIfPresent(StickerPackReference.self, forKey: .packReference)
        self.isEmoji = (try? container.decodeIfPresent(Bool.self, forKey: .isEmoji)) ?? false
        self.documentIds = (try? container.decodeIfPresent([String].self, forKey: .documentIds)) ?? []
    }
}

/// What a finished job hands the store besides the file itself.
struct PatchgramStickerExportStoreExtras {
    let packReference: StickerPackReference?
    let isEmoji: Bool
    let documentIds: [String]
    /// A directory of `<document id>.png` previews, moved into the export.
    let previewsDirectory: URL?
    /// The preview to use as the list thumbnail, copied into the export.
    let thumbnailURL: URL?
}

public final class PatchgramStickerExportStore {
    public static let shared = PatchgramStickerExportStore()

    private let queue = DispatchQueue(label: "org.patchgram.stickerExportStore")
    private let entriesPromise = Promise<[PatchgramStickerExport]>()
    private var didLoad = false

    private init() {
    }

    private var baseDirectory: URL {
        let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = support.appendingPathComponent("PatchgramStickerExports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Every stored export, newest first. Updated whenever one is added or removed.
    public var entries: Signal<[PatchgramStickerExport], NoError> {
        self.queue.async {
            if !self.didLoad {
                self.didLoad = true
                self.entriesPromise.set(.single(self.loadEntries()))
            }
        }
        return self.entriesPromise.get()
    }

    public func entry(id: String) -> Signal<PatchgramStickerExport?, NoError> {
        return self.entries
        |> map { entries in
            return entries.first(where: { $0.id == id })
        }
    }

    private func loadEntries() -> [PatchgramStickerExport] {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: self.baseDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        return contents.compactMap { directory -> PatchgramStickerExport? in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("meta.json")),
                  let meta = try? JSONDecoder().decode(PatchgramStickerExportMeta.self, from: data) else {
                return nil
            }
            let entry = self.entry(meta: meta, directory: directory)
            guard FileManager.default.fileExists(atPath: entry.fileURL.path) else {
                return nil
            }
            return entry
        }.sorted { $0.date > $1.date }
    }

    private func entry(meta: PatchgramStickerExportMeta, directory: URL) -> PatchgramStickerExport {
        return PatchgramStickerExport(id: meta.id, title: meta.title, fileName: meta.fileName, format: meta.format, itemCount: meta.itemCount, failedCount: meta.failedCount, size: meta.size, date: meta.date, directory: directory, packReference: meta.packReference, isEmoji: meta.isEmoji, documentIds: meta.documentIds)
    }

    private func publish() {
        self.didLoad = true
        self.entriesPromise.set(.single(self.loadEntries()))
    }

    /// Moves a finished file into the store. Returns nil when the file could not be kept.
    func add(title: String, fileName: String, format: PatchgramStickerExportFormat, itemCount: Int, failedCount: Int, sourceURL: URL, extras: PatchgramStickerExportStoreExtras) -> PatchgramStickerExport? {
        return self.queue.sync {
            let id = UUID().uuidString
            let directory = self.baseDirectory.appendingPathComponent(id, isDirectory: true)
            let destination = directory.appendingPathComponent(fileName)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: sourceURL, to: destination)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                return nil
            }
            // Previews are a nicety: an export without them still works, so their failures are ignored.
            if let previewsDirectory = extras.previewsDirectory {
                try? FileManager.default.moveItem(at: previewsDirectory, to: directory.appendingPathComponent("previews", isDirectory: true))
            }
            let thumbnailSource = extras.thumbnailURL.flatMap { url -> URL? in
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
                // The thumbnail is usually one of the previews just moved.
                let moved = directory.appendingPathComponent("previews", isDirectory: true).appendingPathComponent(url.lastPathComponent)
                return FileManager.default.fileExists(atPath: moved.path) ? moved : nil
            }
            if let thumbnailSource {
                try? FileManager.default.copyItem(at: thumbnailSource, to: directory.appendingPathComponent("thumb.png"))
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
            let date = Int32(Date().timeIntervalSince1970)
            let meta = PatchgramStickerExportMeta(id: id, title: title, fileName: fileName, format: format, itemCount: itemCount, failedCount: failedCount, size: size, date: date, packReference: extras.packReference, isEmoji: extras.isEmoji, documentIds: extras.documentIds)
            guard let data = try? JSONEncoder().encode(meta), (try? data.write(to: directory.appendingPathComponent("meta.json"), options: .atomic)) != nil else {
                try? FileManager.default.removeItem(at: directory)
                return nil
            }
            self.publish()
            return self.entry(meta: meta, directory: directory)
        }
    }

    public func remove(id: String) {
        self.queue.async {
            try? FileManager.default.removeItem(at: self.baseDirectory.appendingPathComponent(id, isDirectory: true))
            self.publish()
        }
    }

    public func removeAll() {
        self.queue.async {
            try? FileManager.default.removeItem(at: self.baseDirectory)
            self.publish()
        }
    }
}
