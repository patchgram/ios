import Foundation
import TextFormat
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import PresentationDataUtils
import AccountContext
import ItemListUI
import ContextUI
import PatchgramDesignCore

// Local archive restored from d60ef95779^; export and deletion only.

private func patchgramCrashLogTitle(_ entry: PatchgramCrashArchive.Entry) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    // `.medium` is the locale's time with seconds ("Seconds in messages").
    formatter.timeStyle = timestampsShowSeconds ? .medium : .short
    return formatter.string(from: entry.timestamp)
}

private func patchgramCrashLogSubtitle(_ entry: PatchgramCrashArchive.Entry) -> String {
    return entry.appVersion
}

private enum PatchgramCrashLogsEntryTag: ItemListItemTag, Equatable {
    case log(String)

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramCrashLogsEntryTag {
            return self == other
        }
        return false
    }
}

private final class PatchgramCrashLogsContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private final class PatchgramCrashLogsArguments {
    let openLog: (PatchgramCrashArchive.Entry) -> Void
    let clearAll: () -> Void

    init(openLog: @escaping (PatchgramCrashArchive.Entry) -> Void, clearAll: @escaping () -> Void) {
        self.openLog = openLog
        self.clearAll = clearAll
    }
}

private enum PatchgramCrashLogsSection: Int32 {
    case logs
    case actions
}

private enum PatchgramCrashLogsEntry: ItemListNodeEntry {
    case logsHeader
    case empty(String)
    case log(index: Int, entry: PatchgramCrashArchive.Entry, subtitle: String)
    case logsFooter
    case clearAll

    var section: ItemListSectionId {
        switch self {
        case .logsHeader, .empty, .log, .logsFooter:
            return PatchgramCrashLogsSection.logs.rawValue
        case .clearAll:
            return PatchgramCrashLogsSection.actions.rawValue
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
        case .clearAll:
            return 1001
        }
    }

    static func <(lhs: PatchgramCrashLogsEntry, rhs: PatchgramCrashLogsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramCrashLogsEntry, rhs: PatchgramCrashLogsEntry) -> Bool {
        switch (lhs, rhs) {
        case (.logsHeader, .logsHeader), (.logsFooter, .logsFooter), (.clearAll, .clearAll):
            return true
        case let (.empty(lhsText), .empty(rhsText)):
            return lhsText == rhsText
        case let (.log(lhsIndex, lhsEntry, lhsSubtitle), .log(rhsIndex, rhsEntry, rhsSubtitle)):
            return lhsIndex == rhsIndex && lhsEntry == rhsEntry && lhsSubtitle == rhsSubtitle
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramCrashLogsArguments
        switch self {
        case .logsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CRASH LOGS"), sectionId: self.section)
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .log(_, entry, subtitle):
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: patchgramCrashLogTitle(entry),
                label: subtitle,
                labelStyle: .detailText,
                sectionId: self.section,
                style: .blocks,
                action: {
                    arguments.openLog(entry)
                },
                tag: PatchgramCrashLogsEntryTag.log(entry.id)
            )
        case .logsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Crash reports stay on this device until you delete them and can be exported as files. No network logs are included.")), sectionId: self.section)
        case .clearAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Delete All"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.clearAll()
            })
        }
    }
}

public func patchgramCrashLogsController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var shareFileImpl: ((URL, String) -> Void)?
    var findLogNode: ((String) -> ItemListDisclosureItemNode?)?

    // The archive lives on disk rather than in the signal, so a change has to be announced.
    let reloadPromise = ValuePromise<Bool>(true, ignoreRepeated: false)
    var reloadToken = true
    let reload: () -> Void = {
        reloadToken.toggle()
        reloadPromise.set(reloadToken)
    }

    let shareLog: (PatchgramCrashArchive.Entry) -> Void = { entry in
        guard let report = PatchgramCrashArchive.shared.report(for: entry) else {
            return
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Patchgram-Crash-\(entry.id).log")
        guard (try? report.body.write(to: url, options: .atomic)) != nil else {
            return
        }
        shareFileImpl?(url, entry.logName)
    }

    let arguments = PatchgramCrashLogsArguments(
        openLog: { entry in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            // (title, icon asset, destructive, action) — rendered either as the native pull-down
            // anchored to the tapped row, or as the classic sheet under Old Design.
            var options: [(String, String, Bool, () -> Void)] = []
            options.append((patchgramLocalized("Share"), "Chat/Context Menu/Share", false, {
                shareLog(entry)
            }))
            options.append((patchgramLocalized("Delete"), "Chat/Context Menu/Delete", true, {
                PatchgramCrashArchive.shared.remove(id: entry.id)
                reload()
            }))

            let sourceNode = findLogNode?(entry.id)
            if !PatchgramDesign.isLegacyDesignEnabled, let sourceNode {
                var items: [ContextMenuItem] = []
                for (title, iconName, isDestructive, action) in options {
                    items.append(.action(ContextMenuActionItem(text: title, textColor: isDestructive ? .destructive : .primary, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: iconName), color: isDestructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.dismissWithoutContent)
                        // Let the menu finish dismissing before an alert or a share sheet goes up,
                        // or the two presentations race and the second one is swallowed.
                        Queue.mainQueue().after(0.2, action)
                    })))
                }
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .reference(PatchgramCrashLogsContextReferenceContentSource(sourceView: sourceNode.view)),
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
                var items: [ActionSheetItem] = [ActionSheetTextItem(title: patchgramCrashLogTitle(entry))]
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
        clearAll: {
            presentControllerImpl?(textAlertController(
                context: context,
                title: nil,
                text: patchgramLocalized("Delete all stored crash logs?"),
                actions: [
                    TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                    TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Delete All"), action: {
                        PatchgramCrashArchive.shared.removeAll()
                        reload()
                    })
                ]
            ))
        }
    )

    let settingsSignal = patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    |> map { sharedData -> PatchgramSettings in
        return sharedData
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        settingsSignal,
        reloadPromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, settings, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))

        let logs = PatchgramCrashArchive.shared.entries()
        var entries: [PatchgramCrashLogsEntry] = []
        entries.append(.logsHeader)
        if logs.isEmpty {
            entries.append(.empty(patchgramLocalized("No captured crash reports.")))
        } else {
            for (index, log) in logs.enumerated() {
                entries.append(.log(index: index, entry: log, subtitle: patchgramCrashLogSubtitle(log)))
            }
        }
        entries.append(.logsFooter)
        if !logs.isEmpty {
            entries.append(.clearAll)
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Crash Logs")),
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
        return controller?.itemNode(forTag: PatchgramCrashLogsEntryTag.log(id)) as? ItemListDisclosureItemNode
    }
    shareFileImpl = { [weak controller] url, fileName in
        guard let controller else {
            return
        }
        patchgramShareLocalFile(context: context, url: url, fileName: fileName, mimeType: "text/plain", from: controller)
    }
    return controller
}
