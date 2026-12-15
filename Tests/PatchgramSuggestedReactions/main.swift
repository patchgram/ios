import Foundation
import SwiftSignalKit
let available: [MessageReaction.Reaction] = ["a", "b", "c", "d", "e", "f", "g", "h"].map { .builtin($0) }
let expectedDefaults = Array(available.prefix(7))
let defaults = PatchgramRuntime.defaultSuggestedReactionValues(available: available, top: [.custom(42), .builtin("disabled"), .builtin("b"), .stars, .custom(42)])
assert(defaults == expectedDefaults, "recent message selections must not change the default suggestion order")
assert(PatchgramRuntime.defaultSuggestedReactionValues(available: available, top: [.builtin("h"), .builtin("c"), .custom(99)]) == expectedDefaults)
PatchgramRuntime.suggestReactions = []
assert(PatchgramRuntime.effectiveSuggestedReactionValues(available: available, top: [.custom(42)]) == expectedDefaults)
assert(PatchgramRuntime.suggestReactions.isEmpty, "reading defaults must not persist a reaction selection")
let reordered = ["b", "custom:99", "a", "c", "d", "e", "f"]
PatchgramRuntime.suggestReactions = reordered
assert(PatchgramRuntime.effectiveSuggestedReactionValues(available: available, top: [.builtin("h")]) == reordered.compactMap(PatchgramRuntime.parseSuggestedReaction))
assert(PatchgramRuntime.suggestReactions == reordered)
print("PASS: defaults ignore message reaction history; configured suggestions keep their exact order")

// Paid reactions already authorized by the channel must precede personalized suggestions.
let animation = TelegramMediaFile.Accessor(TelegramMediaFile(id: 1))
func barItem(_ value: MessageReaction.Reaction) -> ReactionItem {
    ReactionItem(reaction: .init(rawValue: value), appearAnimation: animation, stillAnimation: animation, listAnimation: animation, largeListAnimation: nil, applicationAnimation: nil, largeApplicationAnimation: nil, isCustom: false)
}
let barAvailable = AvailableReactions(reactions: available.map { value in
    AvailableReactions.Item(value: value, isEnabled: true, appearAnimation: animation, selectAnimation: animation, centerAnimation: animation, aroundAnimation: animation, activateAnimation: nil, effectAnimation: nil)
})
func reorderedBar(_ values: [MessageReaction.Reaction], allowed: AllowedReactions, files: [Int64: TelegramMediaFile] = [42: TelegramMediaFile(id: 42)]) -> [MessageReaction.Reaction] {
    patchgramApplySuggestedReactions(to: values.map(barItem), availableReactions: barAvailable, allowedReactions: allowed, suggestedFiles: files, topReactions: []).map { $0.reaction.rawValue }
}
PatchgramRuntime.suggestReactions = ["b", "a"]
assert(reorderedBar([.stars, .builtin("a"), .builtin("b")], allowed: .set([.builtin("a"), .builtin("b")])) == [.stars, .builtin("b"), .builtin("a")])
assert(reorderedBar([.stars, .builtin("a"), .builtin("b")], allowed: .all) == [.stars, .builtin("b"), .builtin("a")])
assert(reorderedBar([.builtin("a"), .builtin("b")], allowed: .all) == [.builtin("b"), .builtin("a")])
PatchgramRuntime.suggestReactions = ["custom:42", "b", "a"]
assert(reorderedBar([.stars, .builtin("a"), .builtin("b")], allowed: .set([.builtin("a"), .builtin("b")])) == [.stars, .builtin("b"), .builtin("a")])
assert(reorderedBar([.stars, .builtin("a")], allowed: .all) == [.stars, .custom(42), .builtin("b"), .builtin("a")])
assert(reorderedBar([.stars], allowed: .set([])) == [.stars])
assert(reorderedBar([], allowed: .set([])).isEmpty)
PatchgramRuntime.suggestReactions = []
assert(reorderedBar([.stars, .builtin("a"), .builtin("b")], allowed: .set([.builtin("a"), .builtin("b")])) == [.stars, .builtin("a"), .builtin("b")])
print("PASS: channel paid reaction stays first, custom/builtin ordering and restrictions preserved, no paid reaction synthesized")

PatchgramRuntime.suggestReactions = ["b", "custom:42", "a"]
let configured = PatchgramRuntime.suggestReactions
assert(reorderedBar([.builtin("a"), .builtin("c"), .builtin("b"), .builtin("d")], allowed: .set([.builtin("a"), .builtin("c"), .builtin("b"), .builtin("d")])) == [.builtin("b"), .builtin("a"), .builtin("c"), .builtin("d")])
assert(reorderedBar([.builtin("c"), .builtin("a")], allowed: .set([.builtin("a"), .builtin("c")])) == [.builtin("a"), .builtin("c")])
assert(reorderedBar([.builtin("c"), .builtin("b"), .builtin("a")], allowed: .set([.builtin("a"), .builtin("c")])) == [.builtin("a"), .builtin("c")])
assert(PatchgramRuntime.suggestReactions == configured, "filtering a restricted chat must not change preferences")
print("PASS: configured order survives selection; restricted chats offer allowed favorites followed by the remaining allowed reactions")

// A custom emoji is drawn from its file. Without one the bar leaves it out, and the reaction it replaced moves back into
// its place, which looks like the old choice; hence the picker and the account store the file ahead of the menu.
PatchgramRuntime.suggestReactions = ["a", "custom:42"]
assert(reorderedBar([.builtin("a"), .builtin("b")], allowed: .all) == [.builtin("a"), .custom(42), .builtin("b")])
assert(reorderedBar([.builtin("a"), .builtin("b")], allowed: .all, files: [:]) == [.builtin("a"), .builtin("b")])
let picker = try! String(contentsOfFile: CommandLine.arguments[1] + "/submodules/TelegramUI/Components/EmojiStatusSelectionComponent/Sources/EmojiStatusSelectionComponent.swift", encoding: .utf8)
let chosen = picker.components(separatedBy: "case let .patchgramReactionSelection(completion):")[1].components(separatedBy: "completion(selectedReaction)")[0]
assert(chosen.contains("patchgramStoreChosenEmoji(file:"), "the picker must store the file of the emoji it hands back")
print("PASS: a chosen custom emoji needs its file, and the picker stores it")
