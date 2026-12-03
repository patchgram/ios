import Foundation
import UIKit
import Photos
import UniformTypeIdentifiers
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import ContextUI
import UndoUI
import ZipArchive
import PatchgramDesignCore

// Patchgram: the user-facing half of sticker downloads, behind Patchgram → Appearance → Stickers &
// Emojis & Keyboard → Download Stickers (off by default; `isEnabled`).
//
// Every "Download" item is a glass menu row that opens its format choice in the same menu (original
// file, first-frame PNG, animated GIF — the last one used is checked), the way the app's other
// submenus work. Picking a format starts a background export that a toast follows — progress and
// Cancel while it runs, Open when it is done — and that Sticker Downloads lists.

public enum PatchgramStickerDownload {
    /// Whether menus offer downloading at all.
    public static var isEnabled: Bool {
        return PatchgramRuntime.stickerDownloads
    }

    // MARK: - Menu items

    /// "Download" for one sticker or custom emoji, or several emoji as one ZIP. Opens the format
    /// submenu in the menu it sits in.
    public static func menuItem(
        context: AccountContext,
        items: [PatchgramStickerExportItem],
        title: String? = nil,
        id: AnyHashable? = nil,
        sourcePeerId: EnginePeer.Id? = nil,
        archiveTitle: String? = nil
    ) -> ContextMenuItem {
        let kinds = Set(items.map { PatchgramStickerSourceKind(file: $0.file.media) })
        let start: (PatchgramStickerExportFormat) -> Void = { format in
            self.download(context: context, items: items, format: format, sourcePeerId: sourcePeerId, archiveTitle: archiveTitle)
        }
        return self.formatSubmenuItem(id: id, title: title ?? patchgramLocalized("Download"), kinds: kinds, start: start)
    }

    /// "Download" for stickers whose files are only known once `resolveItems` answers (a message's
    /// custom emoji, which may not be stored yet). `kinds` picks the formats offered.
    public static func menuItem(
        context: AccountContext,
        kinds: Set<PatchgramStickerSourceKind>,
        title: String? = nil,
        id: AnyHashable? = nil,
        sourcePeerId: EnginePeer.Id? = nil,
        archiveTitle: String? = nil,
        resolveItems: Signal<[PatchgramStickerExportItem], NoError>
    ) -> ContextMenuItem {
        return self.formatSubmenuItem(id: id, title: title ?? patchgramLocalized("Download"), kinds: kinds, start: { format in
            let _ = (resolveItems
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { items in
                self.download(context: context, items: items, format: format, sourcePeerId: sourcePeerId, archiveTitle: archiveTitle)
            })
        })
    }

    /// "Download Pack" for a sticker or emoji pack. `preloadedItems` skips loading the pack when the
    /// caller already shows it.
    public static func packMenuItem(context: AccountContext, info: StickerPackCollectionInfo, preloadedItems: [StickerPackItem]?) -> ContextMenuItem {
        return self.formatSubmenuItem(id: nil, title: patchgramLocalized("Download Pack"), kinds: self.packKinds(preloadedItems), start: { format in
            self.downloadPack(context: context, info: info, preloadedItems: preloadedItems, format: format)
        })
    }

    /// For a place without a menu of its own (a pack row's swipe action): the format choice as a glass
    /// menu hanging off `sourceView`.
    public static func presentPackFormatMenu(context: AccountContext, info: StickerPackCollectionInfo, preloadedItems: [StickerPackItem]?, sourceView: UIView, presentInGlobalOverlay: (ViewController) -> Void) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let items = self.formatItems(kinds: self.packKinds(preloadedItems), back: nil, selected: { format in
            self.downloadPack(context: context, info: info, preloadedItems: preloadedItems, format: format)
        })
        let contextController = makeContextController(
            presentationData: presentationData,
            source: .reference(PatchgramStickerDownloadReferenceContentSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        presentInGlobalOverlay(contextController)
    }

    private static func packKinds(_ items: [StickerPackItem]?) -> Set<PatchgramStickerSourceKind> {
        if let items, !items.isEmpty {
            return Set(items.map { PatchgramStickerSourceKind(file: $0.file._parse()) })
        }
        return [.tgs, .webm, .webp]
    }

    private static func formatSubmenuItem(id: AnyHashable?, title: String, kinds: Set<PatchgramStickerSourceKind>, start: @escaping (PatchgramStickerExportFormat) -> Void) -> ContextMenuItem {
        return .action(ContextMenuActionItem(id: id, text: title, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Download"), color: theme.contextMenu.primaryColor)
        }, action: { c, _ in
            guard let c else {
                // Every menu that hosts this row is a stack it can push onto; should one not be, the
                // remembered format is the sensible answer.
                start(PatchgramStickerExportFormatPreference.last)
                return
            }
            let items = self.formatItems(kinds: kinds, back: { [weak c] in
                c?.popItems()
            }, selected: start)
            c.pushItems(items: .single(ContextController.Items(content: .list(items))))
        }))
    }

    /// The format rows: a Back row when pushed, then one row per format with the file type it makes
    /// on its second line. The last format used carries the check.
    static func formatItems(kinds: Set<PatchgramStickerSourceKind>, back: (() -> Void)?, selected: @escaping (PatchgramStickerExportFormat) -> Void) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        if let back {
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Back"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { _, _ in
                back()
            })))
            items.append(.separator)
        }
        let formats = PatchgramStickerExportFormat.available(for: kinds)
        let last = PatchgramStickerExportFormatPreference.last
        let checked = formats.contains(last) ? last : formats[0]
        for format in formats {
            let isChecked = format == checked
            items.append(.action(ContextMenuActionItem(text: format.title(for: kinds), textLayout: .secondLineWithValue(format.subtitle(for: kinds)), icon: { theme in
                if isChecked {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                }
                return UIImage()
            }, action: { _, f in
                f(.default)
                PatchgramStickerExportFormatPreference.last = format
                selected(format)
            }, accessibilityIsSelected: isChecked)))
        }
        return items
    }

    // MARK: - Starting

    public static func download(context: AccountContext, items: [PatchgramStickerExportItem], format: PatchgramStickerExportFormat, sourcePeerId: EnginePeer.Id? = nil, archiveTitle: String? = nil) {
        guard !items.isEmpty else {
            return
        }
        let isEmoji = items.allSatisfy { $0.file.media.isCustomEmoji }
        let title: String
        if items.count == 1 {
            // The emoji the sticker stands for tells one download from another in the list.
            var emoji = ""
            for attribute in items[0].file.media.attributes {
                switch attribute {
                case let .Sticker(displayText, _, _):
                    emoji = displayText
                case let .CustomEmoji(_, _, alt, _):
                    emoji = alt
                default:
                    break
                }
            }
            let base = isEmoji ? patchgramLocalized("Custom emoji") : patchgramLocalized("Sticker")
            title = emoji.isEmpty ? base : "\(base) \(emoji)"
        } else {
            title = archiveTitle ?? patchgramLocalizedFormat("%@ emoji", "\(items.count)")
        }
        self.run(
            context: context,
            title: title,
            format: format,
            sourcePeerId: sourcePeerId,
            forceArchive: items.count > 1,
            isSingle: items.count == 1,
            items: .single(PatchgramStickerExportResolvedItems(pack: nil, items: items))
        )
    }

    public static func downloadPack(context: AccountContext, info: StickerPackCollectionInfo, preloadedItems: [StickerPackItem]?, format: PatchgramStickerExportFormat) {
        let pack = PatchgramStickerExportPackInfo(info)
        let reference = pack.reference
        let makeItems: ([StickerPackItem]) -> PatchgramStickerExportResolvedItems = { packItems in
            return PatchgramStickerExportResolvedItems(pack: pack, items: packItems.map { item in
                let file = item.file._parse()
                let emoji = item.getStringRepresentationsOfIndexKeys().joined()
                return PatchgramStickerExportItem(file: .stickerPack(stickerPack: reference, media: file), emoji: emoji.isEmpty ? nil : emoji)
            })
        }
        let items: Signal<PatchgramStickerExportResolvedItems?, NoError>
        if let preloadedItems, !preloadedItems.isEmpty {
            items = .single(makeItems(preloadedItems))
        } else {
            items = context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
            |> filter { result in
                if case .fetching = result {
                    return false
                }
                return true
            }
            |> take(1)
            |> map { result -> PatchgramStickerExportResolvedItems? in
                if case let .result(_, packItems, _) = result {
                    return makeItems(packItems)
                }
                return nil
            }
        }
        self.run(context: context, title: pack.title, format: format, sourcePeerId: nil, forceArchive: true, isSingle: false, items: items)
    }

    private static func run(
        context: AccountContext,
        title: String,
        format: PatchgramStickerExportFormat,
        sourcePeerId: EnginePeer.Id?,
        forceArchive: Bool,
        isSingle: Bool,
        items: Signal<PatchgramStickerExportResolvedItems?, NoError>
    ) {
        let toastState = PatchgramStickerDownloadToastState()
        let jobId = PatchgramStickerExportManager.shared.start(
            context: context,
            title: title,
            format: format,
            sourcePeerId: sourcePeerId,
            forceArchive: forceArchive,
            items: items,
            retry: {
                self.run(context: context, title: title, format: format, sourcePeerId: sourcePeerId, forceArchive: forceArchive, isSingle: isSingle, items: items)
            },
            completion: { result in
                toastState.finish()
                switch result {
                case let .success(result):
                    self.presentFinishedToast(context: context, result: result)
                case let .failure(failure):
                    self.presentFailureToast(context: context, failure: failure)
                }
            }
        )

        // A sticker that is already cached is done before a toast could even appear; showing one only
        // to replace it with the result a moment later would just flicker.
        Queue.mainQueue().after(isSingle ? 0.6 : 0.0, {
            toastState.present(context: context, jobId: jobId)
        })
    }

    // MARK: - Results

    static func openDetail(context: AccountContext, entry: PatchgramStickerExport) {
        guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
            self.shareToOtherApps(context: context, entry: entry)
            return
        }
        navigationController.pushViewController(patchgramStickerDownloadDetailController(context: context, entryId: entry.id))
    }

    /// The app's own share sheet: pick chats and the file (or the pack's ZIP) is sent there as a document.
    /// Its bottom button, while no chat is picked, hands the file to the system share sheet instead (other
    /// apps, Save to Files, AirDrop).
    public static func share(context: AccountContext, entry: PatchgramStickerExport, present: (ViewController) -> Void) {
        guard let file = self.documentFile(context: context, entry: entry) else {
            self.shareToOtherApps(context: context, entry: entry)
            return
        }
        let controller = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(
            subject: .media(.standalone(media: file), nil),
            preferredAction: .custom(action: ShareControllerAction(title: patchgramLocalized("Share to Other Apps"), action: {
                // After the sheet has gone: two modal presentations at once lose one of them.
                Queue.mainQueue().after(0.4, {
                    self.shareToOtherApps(context: context, entry: entry)
                })
            })),
            // The sheet's own "share to" button exports a media reference through the old share
            // controller, which is not made for a local document; the bottom button covers it.
            externalShare: false
        ))
        present(controller)
    }

    /// The system share sheet with the file itself.
    public static func shareToOtherApps(context: AccountContext, entry: PatchgramStickerExport) {
        guard FileManager.default.fileExists(atPath: entry.fileURL.path) else {
            return
        }
        self.presentNative(context: context, controller: UIActivityViewController(activityItems: [entry.fileURL], applicationActivities: nil))
    }

    /// A local document for the share sheet to send. The media box takes ownership of what it is given, so
    /// it gets a copy: the stored export must stay where it is.
    private static func documentFile(context: AccountContext, entry: PatchgramStickerExport) -> TelegramMediaFile? {
        let temporaryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("\(Int64.random(in: 0 ... Int64.max))-\(entry.fileName)")
        guard (try? FileManager.default.copyItem(at: entry.fileURL, to: temporaryURL)) != nil else {
            return nil
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: temporaryURL.path))?[.size] as? NSNumber)?.int64Value ?? entry.size
        let randomId = Int64.random(in: Int64.min ... Int64.max)
        let resource = LocalFileMediaResource(fileId: randomId, size: size)
        context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: temporaryURL.path)
        // Never the sticker types: a `.tgs` sent as `application/x-tgsticker`, a `.webm` as video or a `.gif`
        // as an image would arrive as a sticker, a video or an animation instead of the file.
        let mimeType = entry.isArchive ? "application/zip" : "application/octet-stream"
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: mimeType,
            size: size,
            attributes: [.FileName(fileName: entry.fileName)],
            alternativeRepresentations: []
        )
    }

    public static func saveToFiles(context: AccountContext, entry: PatchgramStickerExport) {
        guard FileManager.default.fileExists(atPath: entry.fileURL.path) else {
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [entry.fileURL], asCopy: true)
        context.sharedContext.applicationBindings.presentNativeController(picker)
    }

    /// Adds the PNG or GIF result to the Photos library: the file itself, or every image in the ZIP.
    public static func saveToPhotos(context: AccountContext, entry: PatchgramStickerExport) {
        guard entry.format.isPhotoLibraryCompatible else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let report: (String) -> Void = { text in
            Queue.mainQueue().async {
                let toast = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return true })
                context.sharedContext.mainWindow?.present(toast, on: .root)
            }
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: { status in
            guard status == .authorized || status == .limited else {
                report(patchgramLocalized("Allow Patchgram to add photos in Settings to save stickers to Photos."))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                var files: [URL] = []
                var temporaryDirectory: URL?
                if entry.isArchive {
                    let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("PatchgramStickerPhotos-\(UUID().uuidString)", isDirectory: true)
                    temporaryDirectory = directory
                    if SSZipArchive.unzipFile(atPath: entry.fileURL.path, toDestination: directory.path) {
                        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
                        files = names.filter { ["png", "gif"].contains(($0 as NSString).pathExtension.lowercased()) }.map { directory.appendingPathComponent($0) }
                    }
                } else {
                    files = [entry.fileURL]
                }
                guard !files.isEmpty else {
                    if let temporaryDirectory {
                        try? FileManager.default.removeItem(at: temporaryDirectory)
                    }
                    report(patchgramLocalized("The stickers could not be saved to Photos."))
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    for file in files {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil)
                    }
                }, completionHandler: { success, _ in
                    if let temporaryDirectory {
                        try? FileManager.default.removeItem(at: temporaryDirectory)
                    }
                    report(success ? patchgramLocalized("Saved to Photos") : patchgramLocalized("The stickers could not be saved to Photos."))
                })
            }
        })
    }

    private static func presentNative(context: AccountContext, controller: UIViewController) {
        // An iPad presents these as popovers, which need an anchor or they throw.
        if let view = context.sharedContext.mainWindow?.hostView.containerView {
            controller.popoverPresentationController?.sourceView = view
            controller.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: view.bounds.width / 2.0, y: view.bounds.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
        }
        context.sharedContext.applicationBindings.presentNativeController(controller)
    }

    static func sizeString(_ size: Int64, presentationData: PresentationData) -> String {
        return dataSizeString(size, formatting: DataSizeStringFormatting(presentationData: presentationData))
    }

    static func dateString(_ date: Int32) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(date)))
    }

    /// "120 stickers · PNG · 4.2 MB": the line under an export's name.
    static func summary(entry: PatchgramStickerExport, presentationData: PresentationData) -> String {
        var parts: [String] = []
        if entry.isArchive {
            parts.append(patchgramLocalizedFormat(entry.isEmoji ? "%@ emoji" : "Stickers: %@", "\(entry.itemCount)"))
        }
        parts.append(entry.format.shortTitle)
        parts.append(self.sizeString(entry.size, presentationData: presentationData))
        return parts.joined(separator: " · ")
    }

    private static func presentFinishedToast(context: AccountContext, result: PatchgramStickerExportResult) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        var text = self.summary(entry: result.entry, presentationData: presentationData)
        if result.failedCount > 0 {
            text += "\n" + patchgramLocalizedFormat("%@ could not be downloaded and were skipped.", "\(result.failedCount)")
        }
        let toast = UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: patchgramLocalizedFormat("Downloaded: %@", result.entry.title), text: text, timeout: 8.0, customUndoText: patchgramLocalized("Open")),
            elevatedLayout: false,
            action: { action in
                if case .undo = action {
                    self.openDetail(context: context, entry: result.entry)
                }
                return true
            }
        )
        context.sharedContext.mainWindow?.present(toast, on: .root)
    }

    private static func presentFailureToast(context: AccountContext, failure: PatchgramStickerExportFailure) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let toast = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: self.failureText(failure), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return true })
        context.sharedContext.mainWindow?.present(toast, on: .root)
    }

    static func failureText(_ failure: PatchgramStickerExportFailure) -> String {
        switch failure {
        case .packUnavailable:
            return patchgramLocalized("The sticker pack could not be loaded. Please check your connection and try again.")
        case .nothingExported:
            return patchgramLocalized("The stickers could not be downloaded. Please check your connection and try again.")
        case .conversionFailed:
            return patchgramLocalized("The stickers could not be converted to this format. Try another format.")
        case .writeFailed:
            return patchgramLocalized("The file could not be saved. Please make sure the device has enough free space.")
        }
    }

    static func progressText(job: PatchgramStickerExportJob) -> String {
        if job.total == 0 {
            return patchgramLocalized("Preparing…")
        }
        return patchgramLocalizedFormat("%@ of %@", "\(job.completed)", "\(job.total)")
    }
}

final class PatchgramStickerDownloadReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

/// The progress toast of one export: shown once, updated as the job moves, dismissed when it ends.
/// Swiping it away only hides it — the export keeps running and stays listed in Sticker Downloads.
private final class PatchgramStickerDownloadToastState {
    private weak var controller: UndoOverlayController?
    private let disposable = MetaDisposable()
    private var isFinished = false
    private var didPresent = false

    func present(context: AccountContext, jobId: String) {
        guard !self.isFinished else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        // Held strongly on purpose: the job (and its completion, the other owner of this object) can
        // be gone by the time the final nil arrives, and that nil is what dismisses the toast. The
        // cycle ends in `finish()`, which disposes the subscription.
        self.disposable.set((PatchgramStickerExportManager.shared.job(id: jobId)
        |> deliverOnMainQueue).start(next: { job in
            guard let job else {
                self.finish()
                return
            }
            let content: UndoOverlayContent = .progress(
                progress: job.progress,
                title: job.title,
                text: PatchgramStickerDownload.progressText(job: job),
                undoText: patchgramLocalized("Cancel")
            )
            if let controller = self.controller {
                controller.content = content
            } else if !self.isFinished && !self.didPresent {
                self.didPresent = true
                let controller = UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, action: { action in
                    if case .undo = action {
                        PatchgramStickerExportManager.shared.cancel(id: jobId)
                    }
                    return true
                })
                controller.setTimeoutDisabled(true)
                self.controller = controller
                context.sharedContext.mainWindow?.present(controller, on: .root)
            }
        }))
    }

    func finish() {
        self.isFinished = true
        self.disposable.dispose()
        self.controller?.dismiss()
        self.controller = nil
    }
}
