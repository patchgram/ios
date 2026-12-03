import PatchgramDesignCore
import Foundation
import UIKit
import Display
import ItemListUI
import TelegramPresentationData

/// One-shot navigation from a Premium card. Indices are resolved from the actual displayed
/// entries, so conditional settings and search results cannot shift the highlight to other rows.
final class PatchgramSettingsFocus {
    private let targetEntry: String?

    init(targetEntry: String? = nil) {
        self.targetEntry = targetEntry
    }

    func prepare<Entry: ItemListNodeEntry>(entries: [Entry]) -> [Entry] {
        let matches: (Entry) -> Bool = { entry in
            patchgramDeepLinkEntryId(entry) == self.targetEntry || "id:\(entry.stableId)" == self.targetEntry
        }
        if entries.contains(where: matches) {
            self.update(entries: entries, matches: matches)
        } else {
            // Do not enable a setting just to expose its dependent row.
            let parents: [String: String] = [
                "glassControls": "glassType", "giftGridMode": "multiGiftSending", "chooseGiftRecipients": "multiGiftSending",
                "mediaOrigin": "showMediaOrigin", "showDataCenter": "showProfileId", "showDataCenterWithId": "showDataCenter", "myProfileHideId": "showProfileId", "otherProfileHideId": "showProfileId",
                "readMessagesOnAction": "disableReadMessages", "alwaysOfflineSendWarning": "alwaysOffline", "disableReadMessagesExceptions": "disableReadMessages",
                "disableWritingStatusExceptions": "disableWritingStatus", "saveDeletedFromBots": "saveDeletedMessages",
                "roundVideoRearCamera": "roundVideoSelectCamera", "roundVideoCustomPitchValue": "roundVideoCustomPitch",
                "suggestReactionPreview": "suggestReactionHide", "serverSuggestedReactions": "suggestReactionHide", "autoTuneKey": "autoTune", "autoTuneScale": "autoTune", "autoTuneStrength": "autoTune",
                "settingsRecord": "recordCalls", "soundpadSettings": "soundpad",
                "tikTokDownloadType": "downloadTikTokFromLink", "tikTokSourceLink": "downloadTikTokFromLink", "tikTokDescription": "downloadTikTokFromLink", "tikTokAuthor": "downloadTikTokFromLink", "tikTokRichMessage": "downloadTikTokFromLink",
                "language": "languageAutomatic", "wsProxyPreferCloudflare": "proxyMode"
            ]
            let parent = self.targetEntry.flatMap { target -> String? in
                if target.hasPrefix("confirmGift"), target != "confirmGiftActionsWithTwoStep" { return "confirmGiftActionsWithTwoStep" }
                return parents[target]
            }
            self.update(entries: entries) { patchgramDeepLinkEntryId($0) == parent }
        }
        return entries
    }

    private var indices = Set<Int>()
    private var scrollIndex: Int?
    private var deadline: TimeInterval?
    private var overlays: [UIView] = []

    func update<Entry: ItemListNodeEntry>(entries: [Entry], matches: (Entry) -> Bool) {
        self.indices = Set(entries.indices.filter { matches(entries[$0]) })
        if self.deadline == nil {
            self.scrollIndex = self.indices.min()
        }
    }

    func initialScrollToItem() -> ListViewScrollToItem? {
        guard let index = self.scrollIndex, index > 1 else { return nil }
        // Leave room for the section heading immediately above the first feature.
        return ListViewScrollToItem(index: index, position: .top(40.0), animated: false, curve: .Default(duration: 0.0), directionHint: .Down)
    }

    func install(in controller: ItemListController, theme: PresentationTheme) {
        controller.didAppear = { [weak controller, self] firstTime in
            guard firstTime, let controller else { return }
            self.deadline = Date.timeIntervalSinceReferenceDate + 2.0
            self.show(in: controller, color: theme.list.itemAccentColor)
        }
        controller.afterTransactionCompleted = { [weak controller, self] in
            guard let controller else { return }
            self.show(in: controller, color: theme.list.itemAccentColor)
        }
        controller.visibleEntriesUpdated = { [weak controller, self] _ in
            guard let controller else { return }
            self.show(in: controller, color: theme.list.itemAccentColor)
        }
        controller.willDisappear = { [self] _ in
            self.deadline = 0
            self.clear()
        }
    }

    private func clear() {
        self.overlays.forEach { $0.removeFromSuperview() }
        self.overlays.removeAll()
    }

    private func show(in controller: ItemListController, color: UIColor) {
        self.clear()
        guard let deadline = self.deadline else { return }
        let remaining = deadline - Date.timeIntervalSinceReferenceDate
        guard remaining > 0 else { return }
        controller.forEachItemNode { node in
            guard let index = node.index, self.indices.contains(index) else { return }
            let contentBounds = CGRect(origin: .zero, size: node.contentSize)
            let highlightBounds: CGRect
            if let highlightNode = node as? ItemListNavigationHighlightNode {
                highlightBounds = highlightNode.navigationHighlightFrame
            } else if self.targetEntry != nil {
                highlightBounds = contentBounds
            } else {
                return
            }
            // Keep each pulse inside its real block and leave a gap between adjacent rows.
            let frame = highlightBounds.intersection(contentBounds).insetBy(dx: 2.0, dy: 2.0)
            guard !frame.isNull, frame.width > 0, frame.height > 0 else { return }
            let overlay = UIView(frame: frame)
            overlay.isUserInteractionEnabled = false
            overlay.backgroundColor = color.withAlphaComponent(0.18)
            let blockRadius: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 11.0 : 26.0
            overlay.layer.cornerRadius = min(blockRadius - 2.0, frame.height / 2.0)
            overlay.layer.cornerCurve = .continuous
            node.view.addSubview(overlay)
            self.overlays.append(overlay)
            UIView.animate(withDuration: min(0.5, remaining), delay: max(0, remaining - 0.5), options: [.allowUserInteraction], animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
            })
        }
    }
}

/// Names a settings row for `pg://` links: the entry's case name, as the catalog in
/// `PatchgramSettingsDeepLink` spells it. Each entry enum spells its own names in an exhaustive
/// switch, so a new case cannot compile without one. Never derive them from reflection: release
/// builds pass `-disable-reflection-names`, where `Mirror` reports no case labels and
/// `String(describing:)` reports only the type, so no link would ever find its row.
protocol PatchgramDeepLinkEntry {
    var deepLinkEntryId: String { get }
}

func patchgramDeepLinkEntryId<Entry>(_ entry: Entry) -> String {
    if let entry = entry as? PatchgramDeepLinkEntry {
        return entry.deepLinkEntryId
    }
    assertionFailure("\(Entry.self) must conform to PatchgramDeepLinkEntry")
    return ""
}

func patchgramPrepareDeepLinkEntries<Entry: ItemListNodeEntry>(_ entries: [Entry], focus: PatchgramSettingsFocus?) -> [Entry] {
    return focus?.prepare(entries: entries) ?? entries
}
