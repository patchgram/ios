import Foundation
import TextFormat
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import PresentationDataUtils
import AccountContext
import ItemListUI
import ContextUI
import OverlayStatusController
import PatchgramDesignCore

// Patchgram ▸ Settings ▸ Logs: the diagnostic log, one file per launch with Diagnostic Logs on, shared as a zip
// (`PatchgramDiagnosticArchive`) or deleted, as Crash Logs does with crash reports.

private func patchgramDiagnosticLogTitle(_ session: PatchgramDiagnosticSession) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .medium
    return formatter.string(from: session.start)
}

private func patchgramDiagnosticLogSubtitle(_ session: PatchgramDiagnosticSession) -> String {
    return ByteCountFormatter.string(fromByteCount: session.bytes, countStyle: .file)
}

private enum PatchgramDiagnosticLogsEntryTag: ItemListItemTag, Equatable {
    case log(String)

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramDiagnosticLogsEntryTag {
            return self == other
        }
        return false
    }
}

private final class PatchgramDiagnosticLogsContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private final class PatchgramDiagnosticLogsArguments {
    let openLog: (PatchgramDiagnosticSession) -> Void
    let shareAll: () -> Void
    let clearAll: () -> Void

    init(openLog: @escaping (PatchgramDiagnosticSession) -> Void, shareAll: @escaping () -> Void, clearAll: @escaping () -> Void) {
        self.openLog = openLog
        self.shareAll = shareAll
        self.clearAll = clearAll
    }
}

private enum PatchgramDiagnosticLogsSection: Int32 {
    case logs
    case actions
}

private enum PatchgramDiagnosticLogsEntry: ItemListNodeEntry {
    case logsHeader
    case empty(String)
    case log(index: Int, session: PatchgramDiagnosticSession, subtitle: String)
    case logsFooter
    case shareAll
    case clearAll

    var section: ItemListSectionId {
        switch self {
        case .logsHeader, .empty, .log, .logsFooter:
            return PatchgramDiagnosticLogsSection.logs.rawValue
        case .shareAll, .clearAll:
            return PatchgramDiagnosticLogsSection.actions.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .logsHeader:
            return 0
        case .empty:
            return 1
        case let .log(index, _, _):
            return 100 + Int32(index)
        case .logsFooter:
            return 1000
        case .shareAll:
            return 1001
        case .clearAll:
            return 1002
        }
    }

    static func <(lhs: PatchgramDiagnosticLogsEntry, rhs: PatchgramDiagnosticLogsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramDiagnosticLogsEntry, rhs: PatchgramDiagnosticLogsEntry) -> Bool {
        switch (lhs, rhs) {
        case (.logsHeader, .logsHeader), (.logsFooter, .logsFooter), (.shareAll, .shareAll), (.clearAll, .clearAll):
            return true
        case let (.empty(lhsText), .empty(rhsText)):
            return lhsText == rhsText
        case let (.log(lhsIndex, lhsSession, lhsSubtitle), .log(rhsIndex, rhsSession, rhsSubtitle)):
            return lhsIndex == rhsIndex && lhsSession == rhsSession && lhsSubtitle == rhsSubtitle
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramDiagnosticLogsArguments
        switch self {
        case .logsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("DIAGNOSTIC LOGS"), sectionId: self.section)
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .log(_, session, subtitle):
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: patchgramDiagnosticLogTitle(session),
                label: subtitle,
                labelStyle: .detailText,
                sectionId: self.section,
                style: .blocks,
                action: {
                    arguments.openLog(session)
                },
                tag: PatchgramDiagnosticLogsEntryTag.log(session.id)
            )
        case .logsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("One file per launch with Diagnostic Logs on. It is shared as a zip with a summary, the timings and Telegram's MTProto log of that time.")), sectionId: self.section)
        case .shareAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Share All"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.shareAll()
            })
        case .clearAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Delete All"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.clearAll()
            })
        }
    }
}

public func patchgramDiagnosticLogsController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var shareFileImpl: ((URL) -> Void)?
    var findLogNode: ((String) -> ItemListDisclosureItemNode?)?

    // The files live on disk rather than in the signal, so a change has to be announced.
    let reloadPromise = ValuePromise<Bool>(true, ignoreRepeated: false)
    var reloadToken = true
    let reload: () -> Void = {
        reloadToken.toggle()
        reloadPromise.set(reloadToken)
    }

    let share: (PatchgramDiagnosticSession?) -> Void = { session in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
        presentControllerImpl?(statusController)
        let _ = (PatchgramDiagnosticArchive.make(session: session)
        |> deliverOnMainQueue).start(next: { [weak statusController] url in
            statusController?.dismiss()
            if let url {
                shareFileImpl?(url)
            } else {
                presentControllerImpl?(textAlertController(
                    context: context,
                    title: nil,
                    text: patchgramLocalized("Couldn't create the archive."),
                    actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]
                ))
            }
        })
    }

    let arguments = PatchgramDiagnosticLogsArguments(
        openLog: { session in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            // (title, icon asset, destructive, action): the native pull-down anchored to the tapped row, or the
            // classic sheet under Old Design, as on Crash Logs.
            var options: [(String, String, Bool, () -> Void)] = []
            options.append((patchgramLocalized("Share"), "Chat/Context Menu/Share", false, {
                share(session)
            }))
            options.append((patchgramLocalized("Delete"), "Chat/Context Menu/Delete", true, {
                PatchgramDiagnostics.removeFile(session.url)
                reload()
            }))

            let sourceNode = findLogNode?(session.id)
            if !PatchgramDesign.isLegacyDesignEnabled, let sourceNode {
                var items: [ContextMenuItem] = []
                for (title, iconName, isDestructive, action) in options {
                    items.append(.action(ContextMenuActionItem(text: title, textColor: isDestructive ? .destructive : .primary, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: iconName), color: isDestructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.dismissWithoutContent)
                        // Let the menu finish dismissing before an alert or a share sheet goes up.
                        Queue.mainQueue().after(0.2, action)
                    })))
                }
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .reference(PatchgramDiagnosticLogsContextReferenceContentSource(sourceView: sourceNode.view)),
                    items: .single(ContextController.Items(content: .list(items))),
                    gesture: nil
                )
                sourceNode.updateHasContextMenu(hasContextMenu: true)
                contextController.dismissed = { [weak sourceNode] in
                    sourceNode?.updateHasContextMenu(hasContextMenu: false)
                }
                presentInGlobalOverlayImpl?(contextController)
            } else {
                let actionSheet = ActionSheetController(presentationData: presentationData)
                var items: [ActionSheetItem] = [ActionSheetTextItem(title: patchgramDiagnosticLogTitle(session))]
                for (title, _, isDestructive, action) in options {
                    items.append(ActionSheetButtonItem(title: title, color: isDestructive ? .destructive : .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        Queue.mainQueue().after(0.2, action)
                    }))
                }
                actionSheet.setItemGroups([
                    ActionSheetItemGroup(items: items),
                    ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                            actionSheet?.dismissAnimated()
                        })
                    ])
                ])
                presentControllerImpl?(actionSheet)
            }
        },
        shareAll: {
            share(nil)
        },
        clearAll: {
            presentControllerImpl?(textAlertController(
                context: context,
                title: nil,
                text: patchgramLocalized("Delete all diagnostic logs?"),
                actions: [
                    TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                    TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Delete All"), action: {
                        PatchgramDiagnostics.removeFiles()
                        reload()
                    })
                ]
            ))
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        reloadPromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, settings, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))

        let sessions = PatchgramDiagnosticArchive.sessions()
        var entries: [PatchgramDiagnosticLogsEntry] = []
        entries.append(.logsHeader)
        if sessions.isEmpty {
            entries.append(.empty(patchgramLocalized("No logs yet. Turn on Diagnostic Logs and repeat the problem.")))
        } else {
            for (index, session) in sessions.enumerated() {
                entries.append(.log(index: index, session: session, subtitle: patchgramDiagnosticLogSubtitle(session)))
            }
        }
        entries.append(.logsFooter)
        if !sessions.isEmpty {
            entries.append(.shareAll)
            entries.append(.clearAll)
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Logs")),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)),
            style: .blocks,
            animateChanges: true
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findLogNode = { [weak controller] id in
        return controller?.itemNode(forTag: PatchgramDiagnosticLogsEntryTag.log(id)) as? ItemListDisclosureItemNode
    }
    shareFileImpl = { [weak controller] url in
        guard let controller else {
            return
        }
        patchgramShareLocalFile(context: context, url: url, fileName: url.lastPathComponent, mimeType: "application/zip", from: controller)
    }
    return controller
}
