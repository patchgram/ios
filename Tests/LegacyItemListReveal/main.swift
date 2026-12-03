import Foundation
import CoreGraphics
// MOTION
// UI_STUBS

enum PatchgramDesign { static var isLegacyDesignEnabled = false }
enum ContainedViewLayoutTransition { case immediate }
struct ItemListRevealOption { var isDestructive = false }
class Node {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var alpha: CGFloat = 1
    func addSubnode(_ node: Node) {}
}
class ItemListRevealOptionsNode: Node {
    required init(optionSelected: @escaping (ItemListRevealOption) -> Void, tapticAction: @escaping () -> Void) {}
    static func make(optionSelected: @escaping (ItemListRevealOption) -> Void, tapticAction: @escaping () -> Void) -> ItemListRevealOptionsNode {
        // FACTORY
    }
    func setOptions(_ options: [ItemListRevealOption], isLeft: Bool, enableAnimations: Bool) {}
}
final class ItemListRevealOptionsLegacyNode: ItemListRevealOptionsNode {
    var options: [ItemListRevealOption] = []
    var isLeft = false
    var optionNodes: [ItemListRevealOptionLegacyItemNode] = []
    var revealOffset: CGFloat = 0
    var sideInset: CGFloat = 0
    var motionIsExpanded: Bool?
    var legacyTapticAction: () -> Void = {}
    func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        // LEGACY_MEASURE
    }
    func motionParameters(width: CGFloat, sideInset: CGFloat, displayScale: CGFloat) -> ItemListRevealMotionParameters {
        // LEGACY_PARAMETERS
    }
    func render(motion: ItemListRevealMotion) {
        // LEGACY_RENDER
    }
    func containsActionPoint(_ point: CGPoint) -> Bool {
        // LEGACY_HIT
    }
    func updateNodesLayout(transition: ContainedViewLayoutTransition) {
        // LEGACY_LAYOUT
    }
}
enum GestureState { case ended, cancelled, other }
enum UIAccessibility { static var isReduceMotionEnabled = false }
class Row {
    var revealOptionsTopSeparatorNode: Node? = Node()
    var revealOptionsBottomSeparatorNode: Node? = Node()
    var revealOptionsTopSeparatorBaseIsHidden = false
    var revealOptionsBottomSeparatorBaseIsHidden = false
    var revealOptionsTopSeparatorHiddenByPreviousRevealOptions = false
    var revealOptionsBottomSeparatorHiddenByNextRevealOptions = false
    var isRevealOptionsActive = false
    var isNextRevealOptionsActive = false
    var revealOptionsSeparatorAlpha: CGFloat = 1
    var nextRevealOptionsSeparatorAlpha: CGFloat = 1
    var validLayout: Int? = 1
    var revealOptions: (left: [ItemListRevealOption], right: [ItemListRevealOption]) = ([ItemListRevealOption()], [ItemListRevealOption()])
    var revealDirection: CGFloat = 0
    var leftRevealNode: ItemListRevealOptionsNode?
    var rightRevealNode: ItemListRevealOptionsNode?
    var activeRevealNode: ItemListRevealOptionsNode? { revealDirection > 0 ? leftRevealNode : rightRevealNode }
    var enableAnimations = true
    var controlsContainer = Node()
    var motion = ItemListRevealMotion()
    var initiallyRevealedForGesture = false
    var deliveries = 0
    var activeOptions: [ItemListRevealOption] { revealDirection > 0 ? revealOptions.left : revealOptions.right }
    func deliverRevealOption(_ option: ItemListRevealOption, animated: Bool) { deliveries += 1 }
    func renderRevealMotion() {}
    func startRevealAnimation() {}
    func revealOptionsInteractivelyClosed() {}
    func allowsRevealOptionSelectionOnFullSwipe(initiallyRevealed: Bool) -> Bool {
        // BASE_COMMIT_POLICY
    }
    func captureInitialGestureState() {
        // INITIAL_STATE
    }
    func endGesture(state: GestureState, translation: Double, velocity: Double) {
        switch state {
        // END_GESTURE
        default: break
        }
    }
    func updateActiveRevealMetrics() {}
    func setupRevealNode(direction: CGFloat) -> Bool {
        // SETUP
    }
    func updateRevealOptionsSeparatorVisibility() {
        // SEPARATORS
    }
    func updateNextRevealOptionsActive(_ isActive: Bool, separatorAlpha: CGFloat = 1, transition: ContainedViewLayoutTransition) {
        // NEXT_STATE
    }
    func revealOptionsSeparatorAlphaUpdated() { updateRevealOptionsSeparatorVisibility() }
    func nextRevealOptionsActiveStateUpdated(isActive: Bool, transition: ContainedViewLayoutTransition) { updateRevealOptionsSeparatorVisibility() }
}
final class GiftRow: Row {
    override func allowsRevealOptionSelectionOnFullSwipe(initiallyRevealed: Bool) -> Bool {
        // GIFT_COMMIT_POLICY
    }
}
var failures: [String] = []
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { failures.append(message) }
}
for legacy in [true, false] {
    PatchgramDesign.isLegacyDesignEnabled = legacy
    for opacity: CGFloat in [0, 0.25, 1] {
        let row = Row()
        row.isRevealOptionsActive = true
        row.revealOptionsSeparatorAlpha = 1 - opacity
        row.updateRevealOptionsSeparatorVisibility()
        let expected: CGFloat = legacy ? 1 : 1 - opacity
        check(row.revealOptionsTopSeparatorNode!.alpha == expected, "top separator: legacy=\(legacy), surfaceOpacity=\(opacity)")
        check(row.revealOptionsBottomSeparatorNode!.alpha == expected, "bottom separator: legacy=\(legacy), surfaceOpacity=\(opacity)")
        check(row.revealOptionsTopSeparatorNode!.isHidden == !legacy, "revealed top visibility preserves design")
        let previous = Row()
        previous.updateNextRevealOptionsActive(true, separatorAlpha: 1 - opacity, transition: .immediate)
        check(previous.revealOptionsBottomSeparatorNode!.alpha == expected, "previous row bottom: legacy=\(legacy), surfaceOpacity=\(opacity)")
        previous.updateNextRevealOptionsActive(true, separatorAlpha: 0.4, transition: .immediate)
        check(previous.revealOptionsBottomSeparatorNode!.alpha == (legacy ? 1 : 0.4), "already-active neighbor updates fading only in modern design")
        row.revealOptionsTopSeparatorBaseIsHidden = true
        row.updateRevealOptionsSeparatorVisibility()
        check(row.revealOptionsTopSeparatorNode!.isHidden, "design preserves explicitly hidden separators")
    }
    for direction: CGFloat in [-1, 1] {
        let row = Row()
        check(row.setupRevealNode(direction: direction), "reveal setup succeeds")
        check((row.activeRevealNode is ItemListRevealOptionsLegacyNode) == legacy, "editable host selects the design's renderer")
    }
}
for isLeft in [false, true] {
    for inset: CGFloat in [0, 20] {
        let renderer = ItemListRevealOptionsLegacyNode(optionSelected: { _ in }, tapticAction: {})
        renderer.isLeft = isLeft
        renderer.options = [ItemListRevealOption(), ItemListRevealOption(isDestructive: true)]
        renderer.optionNodes = [ItemListRevealOptionLegacyItemNode(width: 74), ItemListRevealOptionLegacyItemNode(width: 60)]
        let measured = renderer.calculateSizeThatFits(CGSize(width: 1000, height: 88))
        check(measured == CGSize(width: 148, height: 88), "legacy measures equal-width strips with full row height")
        renderer.bounds = CGRect(origin: .zero, size: CGSize(width: measured.width + inset, height: measured.height))
        let parameters = renderer.motionParameters(width: 390, sideInset: inset, displayScale: 3)
        check(parameters.openDistance == Double(measured.width + inset), "legacy open distance matches measured strip width including safe inset")
        check(parameters.spacing == 0 && parameters.edgeInset == 0, "legacy motion has no pill gaps or outer padding")
        check(parameters.isDestructive == !isLeft, "primary destructive action follows reveal direction")
        var motion = ItemListRevealMotion()
        motion.configure(parameters)
        for fraction in [0.0, 0.5, 1.0] {
            let distance = parameters.openDistance * fraction
            motion.settle(to: distance, velocity: 0, animated: false)
            renderer.render(motion: motion)
            for node in renderer.optionNodes {
                check(node.frame.minY == 0 && node.frame.height == 88, "legacy strips cover full row height at every reveal distance")
                check(node.lastLayout?.baseSize.height == 88, "legacy layout receives full-height strip content")
            }
            let point = CGPoint(x: isLeft ? renderer.bounds.width - CGFloat(distance) / 2 : CGFloat(distance) / 2, y: 44)
            check(renderer.containsActionPoint(point) == (distance > 0), "only a revealed legacy rectangle receives taps")
            let outside = CGPoint(x: isLeft ? renderer.bounds.width - CGFloat(distance) - 1 : CGFloat(distance) + 1, y: 44)
            check(!renderer.containsActionPoint(outside), "hidden legacy actions cannot intercept the row")
            check(!renderer.containsActionPoint(CGPoint(x: point.x, y: 89)), "legacy hit region ends at row edge")
        }
        motion.begin()
        motion.change(translation: 390, velocity: 0, distanceFromCommitEdge: 0, reduceMotion: true)
        check(motion.isArmed, "full swipe arms the production host motion")
        renderer.render(motion: motion)
        let primary = isLeft ? renderer.optionNodes.first! : renderer.optionNodes.last!
        check(primary.isExpanded && primary.frame.minX == 0 && primary.frame.width >= renderer.bounds.width, "armed swipe expands the primary full-height rectangle")
        motion.settle(to: 0, velocity: 0, animated: false)
        renderer.render(motion: motion)
        check(!renderer.containsActionPoint(CGPoint(x: 1, y: 44)), "closed legacy strips release hit testing")
    }
}
for legacy in [true, false] {
    PatchgramDesign.isLegacyDesignEnabled = legacy
    for initiallyOpen in [false, true] {
        for protectedGift in [false, true] {
            for cancelled in [false, true] {
                let row: Row = protectedGift ? GiftRow() : Row()
                row.revealDirection = 1
                row.isRevealOptionsActive = initiallyOpen
                row.motion.configure(ItemListRevealMotionParameters(width: 390, buttonWidth: 74, spacing: 0, edgeInset: 0, count: 1))
                row.motion.settle(to: initiallyOpen ? 74 : 0, velocity: 0, animated: false)
                row.captureInitialGestureState()
                check(row.initiallyRevealedForGesture == initiallyOpen, "host records whether the swipe starts with actions open")
                row.motion.begin()
                row.motion.change(translation: 390, velocity: 0, distanceFromCommitEdge: 0, reduceMotion: true)
                check(row.motion.isArmed, "host regression starts from an armed full swipe")
                row.endGesture(state: cancelled ? .cancelled : .ended, translation: 390, velocity: 0)
                let expected = !cancelled && (!protectedGift || initiallyOpen)
                check(row.deliveries == (expected ? 1 : 0), "production host commit honors default/gift override and cancellation in both designs")
                if protectedGift && !initiallyOpen && !cancelled {
                    check(row.motion.wantsOpen, "blocked destructive gift swipe opens its actions without deleting")
                }
            }
        }
    }
}
if !failures.isEmpty {
    failures.forEach { print("FAIL: \($0)") }
    exit(1)
}
print("PASS: legacy/modern editable separators, adjacent-row state, renderer selection and motion-driven rectangular geometry/hit testing, and protected gift full-swipe policy")
