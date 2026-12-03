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

// Patchgram → Appearance → Stickers & Emojis & Keyboard → Sticker Downloads: every export, each row
// showing which sticker or pack it is (its thumbnail and name), and its state — running with a bar and
// Cancel, failed with Retry, or done with format, size and date. A finished one opens its own page
// (preview, Share, Save to Files, Save to Photos, Show in Pack, Delete).

private final class PatchgramStickerDownloadsArguments {
    let openEntry: (PatchgramStickerExport) -> Void
    let cancelJob: (String) -> Void
    let retryFailed: (String) -> Void
    let dismissFailed: (String) -> Void
    let deleteEntry: (PatchgramStickerExport) -> Void
    let clearAll: () -> Void
    let setRevealedId: (String?, String?) -> Void

    init(openEntry: @escaping (PatchgramStickerExport) -> Void, cancelJob: @escaping (String) -> Void, retryFailed: @escaping (String) -> Void, dismissFailed: @escaping (String) -> Void, deleteEntry: @escaping (PatchgramStickerExport) -> Void, clearAll: @escaping () -> Void, setRevealedId: @escaping (String?, String?) -> Void) {
        self.openEntry = openEntry
        self.cancelJob = cancelJob
        self.retryFailed = retryFailed
        self.dismissFailed = dismissFailed
        self.deleteEntry = deleteEntry
        self.clearAll = clearAll
        self.setRevealedId = setRevealedId
    }
}

private enum PatchgramStickerDownloadsEntry: ItemListNodeEntry {
    case activeHeader
    case job(Int, PatchgramStickerExportJob, Bool)
    case failedHeader
    case failed(Int, PatchgramStickerExportFailedJob, Bool)
    case finishedHeader
    case entry(Int, PatchgramStickerExport, String, Bool)
    case info(String)
    case clearAll

    var section: ItemListSectionId {
        switch self {
        case .activeHeader, .job:
            return 0
        case .failedHeader, .failed:
            return 1
        case .finishedHeader, .entry, .info:
            return 2
        case .clearAll:
            return 3
        }
    }

    var stableId: AnyHashable {
        switch self {
        case .activeHeader:
            return "activeHeader"
        case let .job(_, job, _):
            return "job-\(job.id)"
        case .failedHeader:
            return "failedHeader"
        case let .failed(_, job, _):
            return "failed-\(job.id)"
        case .finishedHeader:
            return "finishedHeader"
        case let .entry(_, entry, _, _):
            return "entry-\(entry.id)"
        case .info:
            return "info"
        case .clearAll:
            return "clearAll"
        }
    }

    private var sortIndex: Int {
        switch self {
        case .activeHeader:
            return 0
        case let .job(index, _, _):
            return 1 + index
        case .failedHeader:
            return 100_000
        case let .failed(index, _, _):
            return 100_001 + index
        case .finishedHeader:
            return 200_000
        case let .entry(index, _, _, _):
            return 200_001 + index
        case .info:
            return 300_000
        case .clearAll:
            return 400_000
        }
    }

    static func <(lhs: Self, rhs: Self) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    static func ==(lhs: Self, rhs: Self) -> Bool {
        switch lhs {
        case .activeHeader:
            if case .activeHeader = rhs { return true } else { return false }
        case let .job(index, job, revealed):
            if case .job(index, job, revealed) = rhs { return true } else { return false }
        case .failedHeader:
            if case .failedHeader = rhs { return true } else { return false }
        case let .failed(index, job, revealed):
            if case .failed(index, job, revealed) = rhs { return true } else { return false }
        case .finishedHeader:
            if case .finishedHeader = rhs { return true } else { return false }
        case let .entry(index, entry, status, revealed):
            if case .entry(index, entry, status, revealed) = rhs { return true } else { return false }
        case let .info(text):
            if case .info(text) = rhs { return true } else { return false }
        case .clearAll:
            if case .clearAll = rhs { return true } else { return false }
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramStickerDownloadsArguments
        switch self {
        case .activeHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("IN PROGRESS"), sectionId: self.section)
        case let .job(_, job, revealed):
            return PatchgramStickerDownloadItem(theme: presentationData.theme, id: job.id, title: job.title, thumbnailPath: job.thumbnailPath, status: .running(progress: job.progress, text: "\(PatchgramStickerDownload.progressText(job: job)) · \(job.format.shortTitle)"), revealed: revealed, sectionId: self.section, action: {
            }, trailingAction: {
                arguments.cancelJob(job.id)
            }, deleteAction: {
                arguments.cancelJob(job.id)
            }, setIdWithRevealedOptions: arguments.setRevealedId)
        case .failedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("FAILED"), sectionId: self.section)
        case let .failed(_, job, revealed):
            return PatchgramStickerDownloadItem(theme: presentationData.theme, id: job.id, title: job.title, thumbnailPath: nil, status: .failed(text: PatchgramStickerDownload.failureText(job.failure)), revealed: revealed, sectionId: self.section, action: {
                arguments.retryFailed(job.id)
            }, trailingAction: {
                arguments.retryFailed(job.id)
            }, deleteAction: {
                arguments.dismissFailed(job.id)
            }, setIdWithRevealedOptions: arguments.setRevealedId)
        case .finishedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("DOWNLOADED"), sectionId: self.section)
        case let .entry(_, entry, status, revealed):
            let thumbnailPath = FileManager.default.fileExists(atPath: entry.thumbnailURL.path) ? entry.thumbnailURL.path : nil
            return PatchgramStickerDownloadItem(theme: presentationData.theme, id: entry.id, title: entry.title, thumbnailPath: thumbnailPath, status: .done(text: status), revealed: revealed, sectionId: self.section, action: {
                arguments.openEntry(entry)
            }, trailingAction: {
            }, deleteAction: {
                arguments.deleteEntry(entry)
            }, setIdWithRevealedOptions: arguments.setRevealedId)
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .clearAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Clear All"), kind: .destructive, alignment: .center, sectionId: self.section, style: .blocks, action: {
                arguments.clearAll()
            })
        }
    }
}

public func patchgramStickerDownloadsController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    let revealedId = ValuePromise<String?>(nil, ignoreRepeated: true)
    let revealedIdValue = Atomic<String?>(value: nil)

    let arguments = PatchgramStickerDownloadsArguments(openEntry: { entry in
        pushControllerImpl?(patchgramStickerDownloadDetailController(context: context, entryId: entry.id))
    }, cancelJob: { id in
        PatchgramStickerExportManager.shared.cancel(id: id)
    }, retryFailed: { id in
        PatchgramStickerExportManager.shared.retry(id: id)
    }, dismissFailed: { id in
        PatchgramStickerExportManager.shared.dismissFailed(id: id)
    }, deleteEntry: { entry in
        PatchgramStickerExportStore.shared.remove(id: entry.id)
    }, clearAll: {
        presentControllerImpl?(textAlertController(
            context: context,
            title: nil,
            text: patchgramLocalized("Delete all downloaded stickers and packs from this device?"),
            actions: [
                TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Clear All"), action: {
                    PatchgramStickerExportStore.shared.removeAll()
                    PatchgramStickerExportManager.shared.dismissAllFailed()
                })
            ],
            parseMarkdown: false
        ))
    }, setRevealedId: { id, fromId in
        let current = revealedIdValue.with { $0 }
        if (id == nil && fromId == current) || (id != nil && fromId == nil) {
            let _ = revealedIdValue.swap(id)
            revealedId.set(id)
        }
    })

    let signal = combineLatest(
        queue: .mainQueue(),
        context.sharedContext.presentationData,
        PatchgramStickerExportManager.shared.jobs,
        PatchgramStickerExportManager.shared.failed,
        PatchgramStickerExportStore.shared.entries,
        revealedId.get()
    )
    |> map { presentationData, jobs, failed, stored, revealedId -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [PatchgramStickerDownloadsEntry] = []
        if !jobs.isEmpty {
            entries.append(.activeHeader)
            for (index, job) in jobs.enumerated() {
                entries.append(.job(index, job, revealedId == job.id))
            }
        }
        if !failed.isEmpty {
            entries.append(.failedHeader)
            for (index, job) in failed.enumerated() {
                entries.append(.failed(index, job, revealedId == job.id))
            }
        }
        if !stored.isEmpty {
            entries.append(.finishedHeader)
            for (index, entry) in stored.enumerated() {
                var status = "\(PatchgramStickerDownload.summary(entry: entry, presentationData: presentationData)) · \(PatchgramStickerDownload.dateString(entry.date))"
                if entry.failedCount > 0 {
                    status += " · " + patchgramLocalizedFormat("%@ skipped", "\(entry.failedCount)")
                }
                entries.append(.entry(index, entry, status, revealedId == entry.id))
            }
        }
        entries.append(.info(patchgramLocalized("Download a sticker or emoji from its menu, or a whole pack from the ••• menu of the pack. Downloads are kept on this device until you delete them.")))
        if !stored.isEmpty || !failed.isEmpty {
            entries.append(.clearAll)
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Sticker Downloads")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    pushControllerImpl = { [weak controller] c in
        controller?.push(c)
    }
    return controller
}
