import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import PatchgramDesignCore

// One finished export's page: a large preview of the sticker (or a grid of the pack), what the file
// is, and what can be done with it — Share, Save to Files, Save to Photos for PNG and GIF, Show in
// Pack, Delete.

private final class PatchgramStickerDownloadDetailArguments {
    let share: () -> Void
    let saveToFiles: () -> Void
    let saveToPhotos: () -> Void
    let showInPack: () -> Void
    let delete: () -> Void

    init(share: @escaping () -> Void, saveToFiles: @escaping () -> Void, saveToPhotos: @escaping () -> Void, showInPack: @escaping () -> Void, delete: @escaping () -> Void) {
        self.share = share
        self.saveToFiles = saveToFiles
        self.saveToPhotos = saveToPhotos
        self.showInPack = showInPack
        self.delete = delete
    }
}

private enum PatchgramStickerDownloadDetailEntry: ItemListNodeEntry {
    case preview([String], Bool)
    case info(Int, String, String)
    case share
    case saveToFiles
    case saveToPhotos
    case showInPack
    case delete

    var section: ItemListSectionId {
        switch self {
        case .preview:
            return 0
        case .info:
            return 1
        case .share, .saveToFiles, .saveToPhotos, .showInPack:
            return 2
        case .delete:
            return 3
        }
    }

    var stableId: Int {
        switch self {
        case .preview:
            return 0
        case let .info(index, _, _):
            return 10 + index
        case .share:
            return 100
        case .saveToFiles:
            return 101
        case .saveToPhotos:
            return 102
        case .showInPack:
            return 103
        case .delete:
            return 200
        }
    }

    static func <(lhs: Self, rhs: Self) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: Self, rhs: Self) -> Bool {
        switch lhs {
        case let .preview(paths, isSingle):
            if case .preview(paths, isSingle) = rhs { return true } else { return false }
        case let .info(index, title, value):
            if case .info(index, title, value) = rhs { return true } else { return false }
        case .share:
            if case .share = rhs { return true } else { return false }
        case .saveToFiles:
            if case .saveToFiles = rhs { return true } else { return false }
        case .saveToPhotos:
            if case .saveToPhotos = rhs { return true } else { return false }
        case .showInPack:
            if case .showInPack = rhs { return true } else { return false }
        case .delete:
            if case .delete = rhs { return true } else { return false }
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramStickerDownloadDetailArguments
        switch self {
        case let .preview(paths, isSingle):
            return PatchgramStickerDownloadPreviewItem(theme: presentationData.theme, imagePaths: paths, isSingle: isSingle, sectionId: self.section)
        case let .info(_, title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case .share:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Share"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.share)
        case .saveToFiles:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Save to Files"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.saveToFiles)
        case .saveToPhotos:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Save to Photos"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.saveToPhotos)
        case .showInPack:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Show in Pack"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.showInPack)
        case .delete:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Delete"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.delete)
        }
    }
}

func patchgramStickerDownloadDetailController(context: AccountContext, entryId: String) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var dismissImpl: (() -> Void)?
    var navigationControllerImpl: (() -> NavigationController?)?
    let currentEntry = Atomic<PatchgramStickerExport?>(value: nil)

    let arguments = PatchgramStickerDownloadDetailArguments(share: {
        if let entry = currentEntry.with({ $0 }) {
            PatchgramStickerDownload.share(context: context, entry: entry, present: { controller in
                presentControllerImpl?(controller)
            })
        }
    }, saveToFiles: {
        if let entry = currentEntry.with({ $0 }) {
            PatchgramStickerDownload.saveToFiles(context: context, entry: entry)
        }
    }, saveToPhotos: {
        if let entry = currentEntry.with({ $0 }) {
            PatchgramStickerDownload.saveToPhotos(context: context, entry: entry)
        }
    }, showInPack: {
        guard let entry = currentEntry.with({ $0 }), let packReference = entry.packReference, let navigationController = navigationControllerImpl?() else {
            return
        }
        // This page goes first, with the usual back animation, and the pack opens over the screen it
        // returns to; left underneath, it was still there when the pack was closed.
        dismissImpl?()
        Queue.mainQueue().after(0.4, {
            let controller = context.sharedContext.makeStickerPackScreen(context: context, updatedPresentationData: nil, mainStickerPack: packReference, stickerPacks: [packReference], loadedStickerPacks: [], actionTitle: nil, isEditing: false, expandIfNeeded: false, parentNavigationController: navigationController, sendSticker: nil, actionPerformed: nil)
            if let topController = navigationController.viewControllers.last as? ViewController {
                topController.present(controller, in: .window(.root))
            } else {
                context.sharedContext.mainWindow?.present(controller, on: .root)
            }
        })
    }, delete: {
        guard let entry = currentEntry.with({ $0 }) else {
            return
        }
        presentControllerImpl?(textAlertController(
            context: context,
            title: nil,
            text: patchgramLocalized("Delete this download from the device?"),
            actions: [
                TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Delete"), action: {
                    PatchgramStickerExportStore.shared.remove(id: entry.id)
                    dismissImpl?()
                })
            ],
            parseMarkdown: false
        ))
    })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, PatchgramStickerExportStore.shared.entry(id: entryId))
    |> map { presentationData, entry -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let _ = currentEntry.swap(entry)
        var entries: [PatchgramStickerDownloadDetailEntry] = []
        if let entry {
            let previewPaths = entry.documentIds.map { entry.previewURL(documentId: $0).path }
            if !previewPaths.isEmpty {
                entries.append(.preview(previewPaths, !entry.isArchive))
            }
            var infoIndex = 0
            entries.append(.info(infoIndex, patchgramLocalized("File name"), entry.fileName))
            infoIndex += 1
            entries.append(.info(infoIndex, patchgramLocalized("Format"), entry.format.shortTitle))
            infoIndex += 1
            if entry.isArchive {
                entries.append(.info(infoIndex, entry.isEmoji ? patchgramLocalized("Emoji") : patchgramLocalized("Stickers"), "\(entry.itemCount)"))
                infoIndex += 1
                if entry.failedCount > 0 {
                    entries.append(.info(infoIndex, patchgramLocalized("Skipped"), "\(entry.failedCount)"))
                    infoIndex += 1
                }
            }
            entries.append(.info(infoIndex, patchgramLocalized("Size"), PatchgramStickerDownload.sizeString(entry.size, presentationData: presentationData)))
            infoIndex += 1
            entries.append(.info(infoIndex, patchgramLocalized("Date"), PatchgramStickerDownload.dateString(entry.date)))
            entries.append(.share)
            entries.append(.saveToFiles)
            if entry.format.isPhotoLibraryCompatible {
                entries.append(.saveToPhotos)
            }
            if entry.packReference != nil {
                entries.append(.showInPack)
            }
            entries.append(.delete)
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(entry?.title ?? patchgramLocalized("Sticker Downloads")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    dismissImpl = { [weak controller] in
        let _ = (controller?.navigationController as? NavigationController)?.popViewController(animated: true)
    }
    navigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    return controller
}
