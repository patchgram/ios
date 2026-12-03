import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ZipArchive

// Runs sticker exports in the background: resolves the items (loading a pack when needed), fetches
// each file through the media box, converts it on one serial queue, and either keeps the single
// result or zips the lot with a manifest. Progress is published per job so any number of screens
// (the toast, Sticker Downloads) can follow it, and a job survives the screen that started it.

public struct PatchgramStickerExportItem {
    public let file: FileMediaReference
    /// The emoji the sticker stands for, written into a pack's manifest.
    public let emoji: String?

    public init(file: FileMediaReference, emoji: String?) {
        self.file = file
        self.emoji = emoji
    }

    /// For a file shown outside any message (the sticker panel, an emoji picker): addresses it
    /// through the pack it names, so an expired file reference can still be revalidated.
    public init(file: TelegramMediaFile) {
        var packReference: StickerPackReference?
        for attribute in file.attributes {
            switch attribute {
            case let .Sticker(_, reference, _):
                packReference = reference
            case let .CustomEmoji(_, _, _, reference):
                packReference = reference
            default:
                break
            }
            if packReference != nil {
                break
            }
        }
        if let packReference {
            self.init(file: .stickerPack(stickerPack: packReference, media: file), emoji: nil)
        } else {
            self.init(file: .standalone(media: file), emoji: nil)
        }
    }

    /// The pack the sticker belongs to: the one it is addressed through, or the one its file names.
    var packReference: StickerPackReference? {
        if case let .stickerPack(reference, _) = self.file {
            return reference
        }
        for attribute in self.file.media.attributes {
            switch attribute {
            case let .Sticker(_, reference, _):
                if let reference {
                    return reference
                }
            case let .CustomEmoji(_, _, _, reference):
                if let reference {
                    return reference
                }
            default:
                break
            }
        }
        return nil
    }
}

public struct PatchgramStickerExportPackInfo {
    public let id: Int64
    public let accessHash: Int64
    public let title: String
    public let shortName: String
    public let isEmoji: Bool

    public init(id: Int64, accessHash: Int64, title: String, shortName: String, isEmoji: Bool) {
        self.id = id
        self.accessHash = accessHash
        self.title = title
        self.shortName = shortName
        self.isEmoji = isEmoji
    }

    public init(_ info: StickerPackCollectionInfo) {
        self.init(id: info.id.id, accessHash: info.accessHash, title: info.title, shortName: info.shortName, isEmoji: info.flags.contains(.isEmoji))
    }

    var reference: StickerPackReference {
        return .id(id: self.id, accessHash: self.accessHash)
    }
}

struct PatchgramStickerExportResolvedItems {
    let pack: PatchgramStickerExportPackInfo?
    let items: [PatchgramStickerExportItem]
}

public struct PatchgramStickerExportJob: Equatable {
    public let id: String
    public let title: String
    public let format: PatchgramStickerExportFormat
    /// Zero while a pack is still being loaded.
    public let total: Int
    public let completed: Int
    public let failed: Int
    /// The first exported sticker's preview, once there is one.
    public let thumbnailPath: String?

    public var progress: CGFloat {
        guard self.total > 0 else {
            return 0.0
        }
        return CGFloat(self.completed) / CGFloat(self.total)
    }
}

public enum PatchgramStickerExportFailure: Error {
    /// The pack could not be loaded at all.
    case packUnavailable
    /// Not a single file could be downloaded.
    case nothingExported
    /// The files arrived, but none could be converted to the chosen format.
    case conversionFailed
    /// The archive or the stored file could not be written (usually: no free space).
    case writeFailed
}

/// An export that ended without a file. Kept for this run of the app so the list can offer Retry.
public struct PatchgramStickerExportFailedJob: Equatable {
    public let id: String
    public let title: String
    public let format: PatchgramStickerExportFormat
    public let failure: PatchgramStickerExportFailure
    public let date: Int32
}

public struct PatchgramStickerExportResult {
    public let entry: PatchgramStickerExport
    /// Files that were skipped because they could not be downloaded or converted.
    public let failedCount: Int
}

private final class PatchgramStickerExportOperation {
    let id: String
    let context: AccountContext
    let title: String
    let format: PatchgramStickerExportFormat
    let sourcePeerId: EnginePeer.Id?
    let forceArchive: Bool
    let retry: () -> Void
    let completion: (Result<PatchgramStickerExportResult, PatchgramStickerExportFailure>) -> Void
    let directory: URL
    let contentDirectory: URL
    let previewsDirectory: URL
    var thumbnailPath: String?

    var pack: PatchgramStickerExportPackInfo?
    var items: [PatchgramStickerExportItem] = []
    var resolved = false
    var nextIndex = 0
    var active: [Int: DisposableSet] = [:]
    var completed = 0
    var failed = 0
    /// Index → file name inside the archive, for the manifest.
    var outputs: [Int: String] = [:]
    var failures: [Int: String] = [:]
    var isFinishing = false
    let cancelled = Atomic<Bool>(value: false)
    let resolveDisposable = MetaDisposable()
    var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(id: String, context: AccountContext, title: String, format: PatchgramStickerExportFormat, sourcePeerId: EnginePeer.Id?, forceArchive: Bool, retry: @escaping () -> Void, completion: @escaping (Result<PatchgramStickerExportResult, PatchgramStickerExportFailure>) -> Void) throws {
        self.id = id
        self.context = context
        self.title = title
        self.format = format
        self.sourcePeerId = sourcePeerId
        self.forceArchive = forceArchive
        self.retry = retry
        self.completion = completion
        self.directory = PatchgramStickerExportManager.runDirectory.appendingPathComponent(id, isDirectory: true)
        self.contentDirectory = self.directory.appendingPathComponent("content", isDirectory: true)
        // Beside the archive's content, not in it: previews are for this app, not for the person the ZIP goes to.
        self.previewsDirectory = self.directory.appendingPathComponent("previews", isDirectory: true)
        try FileManager.default.createDirectory(at: self.contentDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: self.previewsDirectory, withIntermediateDirectories: true)
    }

    var isSingleFile: Bool {
        return !self.forceArchive && self.pack == nil && self.items.count == 1
    }

    func dispose() {
        let _ = self.cancelled.swap(true)
        self.resolveDisposable.dispose()
        for disposable in self.active.values {
            disposable.dispose()
        }
        self.active.removeAll()
    }
}

public final class PatchgramStickerExportManager {
    public static let shared = PatchgramStickerExportManager()

    /// Fetches in flight at once. Conversion is serial regardless (see `conversionQueue`).
    private let maximumConcurrentItems = 3
    /// How long one file may take to arrive before it is counted as failed and skipped.
    private let itemTimeout: Double = 90.0

    private let queue = Queue.mainQueue()
    /// Rendering a GIF holds every frame of a sticker in memory, so only one conversion runs at a time.
    private let conversionQueue = Queue(name: "org.patchgram.stickerExport.conversion", qos: .userInitiated)
    private var operations: [String: PatchgramStickerExportOperation] = [:]
    private var order: [String] = []
    private let jobsPromise = ValuePromise<[PatchgramStickerExportJob]>([], ignoreRepeated: true)
    private var failedJobs: [PatchgramStickerExportFailedJob] = []
    private var retryActions: [String: () -> Void] = [:]
    private let failedJobsPromise = ValuePromise<[PatchgramStickerExportFailedJob]>([], ignoreRepeated: true)
    /// The side of a stored preview, in pixels: a list thumbnail and a grid cell at 3x.
    static let previewSide: CGFloat = 192.0

    private static let baseDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("PatchgramStickerExport", isDirectory: true)
    /// This launch's working directory. Jobs work only in here, so clearing what earlier launches left behind
    /// can never touch a job of this one: the cleanup used to delete the whole base directory asynchronously
    /// from this initializer, which the first export of a launch runs, and so removed that export's own
    /// directory before it could write its files ("could not be downloaded", whatever the network did).
    fileprivate static let runDirectory = PatchgramStickerExportManager.baseDirectory.appendingPathComponent("run-\(UUID().uuidString)", isDirectory: true)

    private init() {
        let baseDirectory = PatchgramStickerExportManager.baseDirectory
        let runDirectory = PatchgramStickerExportManager.runDirectory
        Queue.concurrentDefaultQueue().async {
            // Left over from a run the system killed mid-export.
            let contents = (try? FileManager.default.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil)) ?? []
            for item in contents where item.lastPathComponent != runDirectory.lastPathComponent {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    /// Exports in progress, oldest first.
    public var jobs: Signal<[PatchgramStickerExportJob], NoError> {
        return self.jobsPromise.get()
    }

    /// Exports that failed during this run of the app, newest first.
    public var failed: Signal<[PatchgramStickerExportFailedJob], NoError> {
        return self.failedJobsPromise.get()
    }

    /// Starts a failed export again with the same stickers and format.
    public func retry(id: String) {
        self.queue.async {
            guard let retry = self.retryActions.removeValue(forKey: id) else {
                return
            }
            self.failedJobs.removeAll(where: { $0.id == id })
            self.failedJobsPromise.set(self.failedJobs)
            retry()
        }
    }

    public func dismissFailed(id: String) {
        self.queue.async {
            self.retryActions.removeValue(forKey: id)
            self.failedJobs.removeAll(where: { $0.id == id })
            self.failedJobsPromise.set(self.failedJobs)
        }
    }

    public func dismissAllFailed() {
        self.queue.async {
            self.retryActions.removeAll()
            self.failedJobs.removeAll()
            self.failedJobsPromise.set(self.failedJobs)
        }
    }

    public func job(id: String) -> Signal<PatchgramStickerExportJob?, NoError> {
        return self.jobsPromise.get()
        |> map { jobs in
            return jobs.first(where: { $0.id == id })
        }
        |> distinctUntilChanged
    }

    /// Starts an export and returns its id. `completion` is called on the main queue, and not at
    /// all when the job is cancelled.
    @discardableResult
    func start(
        context: AccountContext,
        title: String,
        format: PatchgramStickerExportFormat,
        sourcePeerId: EnginePeer.Id?,
        forceArchive: Bool,
        items: Signal<PatchgramStickerExportResolvedItems?, NoError>,
        retry: @escaping () -> Void,
        completion: @escaping (Result<PatchgramStickerExportResult, PatchgramStickerExportFailure>) -> Void
    ) -> String {
        assert(self.queue.isCurrent())
        let id = UUID().uuidString
        let operation: PatchgramStickerExportOperation
        do {
            operation = try PatchgramStickerExportOperation(id: id, context: context, title: title, format: format, sourcePeerId: sourcePeerId, forceArchive: forceArchive, retry: retry, completion: completion)
        } catch {
            completion(.failure(.writeFailed))
            return id
        }
        self.operations[id] = operation
        self.order.append(id)
        operation.backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "PatchgramStickerExport", expirationHandler: { [weak operation] in
            Queue.mainQueue().async {
                guard let operation, operation.backgroundTask != .invalid else {
                    return
                }
                UIApplication.shared.endBackgroundTask(operation.backgroundTask)
                operation.backgroundTask = .invalid
            }
        })
        self.publish()

        operation.resolveDisposable.set((items
        |> take(1)
        |> deliverOn(self.queue)).start(next: { [weak self, weak operation] resolved in
            guard let self, let operation, self.operations[operation.id] === operation else {
                return
            }
            guard let resolved, !resolved.items.isEmpty else {
                self.finish(operation: operation, result: .failure(.packUnavailable))
                return
            }
            // A pack can list the same document twice; it would only overwrite itself in the archive.
            var seen = Set<Int64>()
            operation.items = resolved.items.filter { seen.insert($0.file.media.fileId.id).inserted }
            operation.pack = resolved.pack
            operation.resolved = true
            self.publish()
            self.startMoreItems(operation: operation)
        }))
        return id
    }

    public func cancel(id: String) {
        self.queue.async {
            guard let operation = self.operations[id] else {
                return
            }
            self.remove(operation: operation)
        }
    }

    // MARK: - Pipeline

    private func publish() {
        assert(self.queue.isCurrent())
        let jobs = self.order.compactMap { id -> PatchgramStickerExportJob? in
            guard let operation = self.operations[id] else {
                return nil
            }
            return PatchgramStickerExportJob(id: id, title: operation.title, format: operation.format, total: operation.resolved ? operation.items.count : 0, completed: operation.completed, failed: operation.failed, thumbnailPath: operation.thumbnailPath)
        }
        self.jobsPromise.set(jobs)
    }

    private func remove(operation: PatchgramStickerExportOperation) {
        assert(self.queue.isCurrent())
        guard self.operations[operation.id] === operation else {
            return
        }
        self.operations.removeValue(forKey: operation.id)
        self.order.removeAll(where: { $0 == operation.id })
        operation.dispose()
        if operation.backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(operation.backgroundTask)
            operation.backgroundTask = .invalid
        }
        let directory = operation.directory
        Queue.concurrentDefaultQueue().async {
            try? FileManager.default.removeItem(at: directory)
        }
        self.publish()
    }

    private func startMoreItems(operation: PatchgramStickerExportOperation) {
        assert(self.queue.isCurrent())
        guard self.operations[operation.id] === operation, !operation.isFinishing else {
            return
        }
        while operation.active.count < self.maximumConcurrentItems && operation.nextIndex < operation.items.count {
            let index = operation.nextIndex
            operation.nextIndex += 1
            self.startItem(operation: operation, index: index)
        }
        if operation.nextIndex >= operation.items.count && operation.active.isEmpty {
            self.finishItems(operation: operation)
        }
    }

    private func startItem(operation: PatchgramStickerExportOperation, index: Int) {
        let disposables = DisposableSet()
        operation.active[index] = disposables

        let item = operation.items[index]
        let file = item.file.media
        let kind = PatchgramStickerSourceKind(file: file)
        let format = operation.format
        let outputName = "\(file.fileId.id).\(format.fileExtension(for: kind))"
        let outputURL = operation.contentDirectory.appendingPathComponent(outputName)
        let previewURL = operation.previewsDirectory.appendingPathComponent("\(file.fileId.id).png")
        let engine = operation.context.engine

        disposables.add(engine.resources.fetch(
            reference: item.file.resourceReference(file.resource),
            userLocation: operation.sourcePeerId.flatMap { .peer($0) } ?? .other,
            userContentType: .sticker
        ).start(error: { [weak self, weak operation] _ in
            Queue.mainQueue().async {
                guard let self, let operation else {
                    return
                }
                self.completeItem(operation: operation, index: index, outputName: nil, failure: "download failed")
            }
        }))

        let data = engine.resources.data(resource: EngineMediaResource(file.resource), waitUntilFetchStatus: true)
        |> filter { $0.isComplete }
        |> take(1)
        |> map { data -> EngineMediaResource.ResourceData? in
            return data
        }
        |> timeout(self.itemTimeout, queue: self.queue, alternate: .single(nil))
        |> deliverOn(self.queue)

        disposables.add(data.start(next: { [weak self, weak operation] data in
            guard let self, let operation, operation.active[index] === disposables else {
                return
            }
            guard let data else {
                self.completeItem(operation: operation, index: index, outputName: nil, failure: "download timed out")
                return
            }
            let cancelled = operation.cancelled
            self.conversionQueue.async {
                var failure: String?
                if cancelled.with({ $0 }) {
                    return
                }
                do {
                    try PatchgramStickerExportRenderer.export(sourcePath: data.path, kind: kind, format: format, to: outputURL, isCancelled: { cancelled.with { $0 } })
                } catch {
                    failure = "conversion failed"
                }
                let hasPreview = failure == nil && PatchgramStickerExportRenderer.writePreview(sourcePath: data.path, kind: kind, side: PatchgramStickerExportManager.previewSide, to: previewURL)
                Queue.mainQueue().async {
                    if hasPreview && operation.thumbnailPath == nil {
                        operation.thumbnailPath = previewURL.path
                    }
                    self.completeItem(operation: operation, index: index, outputName: failure == nil ? outputName : nil, failure: failure)
                }
            }
        }))
    }

    private func completeItem(operation: PatchgramStickerExportOperation, index: Int, outputName: String?, failure: String?) {
        assert(self.queue.isCurrent())
        guard self.operations[operation.id] === operation, let disposables = operation.active.removeValue(forKey: index) else {
            return
        }
        disposables.dispose()
        operation.completed += 1
        if let outputName {
            operation.outputs[index] = outputName
        } else {
            operation.failed += 1
            operation.failures[index] = failure ?? "failed"
        }
        self.publish()
        self.startMoreItems(operation: operation)
    }

    private func finishItems(operation: PatchgramStickerExportOperation) {
        assert(self.queue.isCurrent())
        guard !operation.isFinishing else {
            return
        }
        operation.isFinishing = true
        guard !operation.outputs.isEmpty else {
            // Say what actually went wrong: a network problem only when something failed to arrive.
            let onlyConversionFailed = !operation.failures.isEmpty && operation.failures.values.allSatisfy { $0 == "conversion failed" }
            self.finish(operation: operation, result: .failure(onlyConversionFailed ? .conversionFailed : .nothingExported))
            return
        }

        let isSingleFile = operation.isSingleFile
        let title = operation.title
        let format = operation.format
        let itemCount = operation.outputs.count
        let failedCount = operation.failed
        let contentDirectory = operation.contentDirectory
        let directory = operation.directory
        let manifest = self.manifest(operation: operation)
        let archiveName = self.archiveName(operation: operation)
        let singleName = operation.outputs.values.first
        let cancelled = operation.cancelled
        let exportedIndices = operation.outputs.keys.sorted()
        let firstItem = operation.items.first
        let extras = PatchgramStickerExportStoreExtras(
            packReference: operation.pack?.reference ?? firstItem?.packReference,
            isEmoji: operation.pack?.isEmoji ?? operation.items.allSatisfy { $0.file.media.isCustomEmoji },
            documentIds: exportedIndices.map { "\(operation.items[$0].file.media.fileId.id)" },
            previewsDirectory: operation.previewsDirectory,
            thumbnailURL: exportedIndices.first.map { operation.previewsDirectory.appendingPathComponent("\(operation.items[$0].file.media.fileId.id).png") }
        )

        self.conversionQueue.async {
            if cancelled.with({ $0 }) {
                return
            }
            var entry: PatchgramStickerExport?
            if isSingleFile, let singleName {
                entry = PatchgramStickerExportStore.shared.add(title: title, fileName: singleName, format: format, itemCount: 1, failedCount: 0, sourceURL: contentDirectory.appendingPathComponent(singleName), extras: extras)
            } else {
                if let manifestData = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
                    try? manifestData.write(to: contentDirectory.appendingPathComponent("manifest.json"), options: .atomic)
                }
                let zipURL = directory.appendingPathComponent(archiveName)
                if SSZipArchive.createZipFile(atPath: zipURL.path, withContentsOfDirectory: contentDirectory.path, keepParentDirectory: false), !cancelled.with({ $0 }) {
                    entry = PatchgramStickerExportStore.shared.add(title: title, fileName: archiveName, format: format, itemCount: itemCount, failedCount: failedCount, sourceURL: zipURL, extras: extras)
                }
            }
            Queue.mainQueue().async {
                if let entry {
                    self.finish(operation: operation, result: .success(PatchgramStickerExportResult(entry: entry, failedCount: failedCount)))
                } else {
                    self.finish(operation: operation, result: .failure(.writeFailed))
                }
            }
        }
    }

    private func finish(operation: PatchgramStickerExportOperation, result: Result<PatchgramStickerExportResult, PatchgramStickerExportFailure>) {
        assert(self.queue.isCurrent())
        guard self.operations[operation.id] === operation else {
            return
        }
        self.remove(operation: operation)
        if case let .failure(failure) = result {
            let failedJob = PatchgramStickerExportFailedJob(id: operation.id, title: operation.title, format: operation.format, failure: failure, date: Int32(Date().timeIntervalSince1970))
            self.failedJobs.insert(failedJob, at: 0)
            self.retryActions[operation.id] = operation.retry
            self.failedJobsPromise.set(self.failedJobs)
        }
        operation.completion(result)
    }

    // MARK: - Archive contents

    private func archiveName(operation: PatchgramStickerExportOperation) -> String {
        let base: String
        if let pack = operation.pack {
            base = patchgramStickerExportSafeFilename(pack.shortName.isEmpty ? pack.title : pack.shortName, fallback: "pack_\(pack.id)")
        } else {
            base = patchgramStickerExportSafeFilename(operation.title, fallback: "stickers")
        }
        switch operation.format {
        case .original:
            return "\(base).zip"
        case .png, .gif:
            return "\(base)_\(operation.format.rawValue).zip"
        }
    }

    /// `manifest.json`: which file is which sticker and the emoji it stands for, in pack order, plus
    /// whatever had to be skipped. Ids are strings so 64-bit values survive JavaScript readers.
    private func manifest(operation: PatchgramStickerExportOperation) -> [String: Any] {
        var result: [String: Any] = [
            "format": operation.format.rawValue,
            "exported_at": ISO8601DateFormatter().string(from: Date()),
            "generator": "Patchgram"
        ]
        if let pack = operation.pack {
            result["pack"] = [
                "id": "\(pack.id)",
                "title": pack.title,
                "short_name": pack.shortName,
                "type": pack.isEmoji ? "emoji" : "stickers",
                "link": pack.shortName.isEmpty ? "" : (pack.isEmoji ? "https://t.me/addemoji/\(pack.shortName)" : "https://t.me/addstickers/\(pack.shortName)")
            ]
        }
        var items: [[String: Any]] = []
        var skipped: [[String: Any]] = []
        for (index, item) in operation.items.enumerated() {
            let file = item.file.media
            var entry: [String: Any] = [
                "document_id": "\(file.fileId.id)",
                "source_type": PatchgramStickerSourceKind(file: file).rawValue,
                "emoji": item.emoji ?? ""
            ]
            if let name = operation.outputs[index] {
                entry["file"] = name
                items.append(entry)
            } else {
                entry["reason"] = operation.failures[index] ?? "failed"
                skipped.append(entry)
            }
        }
        result["items"] = items
        if !skipped.isEmpty {
            result["skipped"] = skipped
        }
        return result
    }
}
