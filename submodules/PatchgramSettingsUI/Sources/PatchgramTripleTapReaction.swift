import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences
import AccountContext
import EmojiStatusSelectionComponent
import EntityKeyboard

// Patchgram triple-tap reaction: the reaction a quick triple tap on a message sets, picked with the
// same picker as Telegram's quick reaction. Applying it lives with the double tap
// (`patchgramTripleTapReaction` in ChatMessageItemCommon).

/// Opens the reaction picker over the row's icon and stores whatever is chosen.
func patchgramPresentTripleTapReactionPicker(context: AccountContext, controller: ViewController, sourceView: UIView) {
    let _ = (combineLatest(queue: .mainQueue(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.engine.stickers.availableReactions()
    )
    |> take(1)
    |> deliverOnMainQueue).start(next: { [weak controller, weak sourceView] sharedData, availableReactions in
        guard let controller, let sourceView else {
            return
        }
        let settings = sharedData

        var selectedItems = Set<EngineMedia.Id>()
        if let current = PatchgramRuntime.parseSuggestedReaction(settings.tripleTapReaction) {
            switch current {
            case let .custom(fileId):
                selectedItems.insert(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId))
            default:
                if let availableReactions {
                    for available in availableReactions.reactions where available.value == current {
                        selectedItems.insert(available.selectAnimation.fileId)
                        break
                    }
                }
            }
        }

        controller.present(EmojiStatusSelectionController(
            context: context,
            mode: .patchgramReactionSelection(completion: { reaction in
                // Paid reactions have no stored form: a triple tap never spends Stars.
                guard let reaction, let value = PatchgramRuntime.formatSuggestedReaction(reaction) else {
                    return
                }
                PatchgramRuntime.tripleTapReaction = reaction
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    return settings.withUpdatedTripleTapReaction(value)
                }).start()
            }),
            sourceView: sourceView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                isStandalone: false,
                subject: .quickReaction,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: context.account.peerId,
                selectedItems: selectedItems
            ),
            currentSelection: nil,
            destinationItemView: { [weak sourceView] in
                return sourceView
            }
        ), in: .window(.root))
    })
}
