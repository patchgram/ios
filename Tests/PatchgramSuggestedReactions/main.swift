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
func reorderedBar(_ values: [MessageReaction.Reaction], allowed: AllowedReactions) -> [MessageReaction.Reaction] {
    patchgramApplySuggestedReactions(to: values.map(barItem), availableReactions: barAvailable, allowedReactions: allowed, suggestedFiles: [42: TelegramMediaFile(id: 42)], topReactions: []).map { $0.reaction.rawValue }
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
