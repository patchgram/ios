import Foundation
import CoreGraphics

var failures = 0
var checks = 0
func check(_ value: Bool, _ label: String) {
    checks += 1
    if !value { failures += 1; print("FAIL: \(label)") }
}
final class Bag<T> {
    var values: [T] = []
    func add(_ value: T) -> Int { values.append(value); return values.count - 1 }
    func copyItems() -> [T] { values }
}
final class Weak<T: AnyObject> { weak var value: T?; init(_ value: T) { self.value = value } }
class Layer {
    var contents: AnyObject?
    var frame = CGRect.zero
    weak var superlayer: Layer?
    var alpha: CGFloat = 1
    func addSublayer(_ layer: Layer) { layer.superlayer = self }
    func removeFromSuperlayer() { superlayer = nil }
}
typealias UIColor = Int
class MultiAnimationRenderTarget: Layer {
    var shouldBeAnimating = false
    var updates = 0
    var loopUpdates = 0
    var blurredRepresentationTarget: Layer?
    var blurredRepresentationBackgroundColor: UIColor?
    let updateStateCallbacks = Bag<() -> Void>()
    func transitionToContents(_ contents: AnyObject, didLoop: Bool) {
        updates += 1; loopUpdates += didLoop ? 1 : 0; self.contents = contents
    }
}
final class Image { let cgImage: AnyObject? = NSObject() }
final class Frame {
    var contentsAsImage: Image? = Image()
    var contentsAsCVPixelBuffer: AnyObject?
    func blurredRepresentation(color: UIColor?) -> Image? { Image() }
}
final class ItemAnimationContext {
    let targets = Bag<Weak<MultiAnimationRenderTarget>>()
    var currentFrame: Frame?
    var stateUpdates = 0
    func updateIsPlaying() { stateUpdates += 1 }
    // ADDED_TARGET
    func deliver(frame: Frame, didLoop: Bool) {
        currentFrame = frame
        let currentFrame = (frame: frame, didLoop: didLoop)
        let strongSelf = self
        // FRAME_DELIVERY
    }
}
func installStateCallback(target: MultiAnimationRenderTarget, itemContext: ItemAnimationContext) {
    // STATE_CALLBACK
    _ = updateStateIndex
}
let animation = ItemAnimationContext()
let targets = (0..<1000).map { _ in MultiAnimationRenderTarget() }
for (index, target) in targets.enumerated() {
    target.shouldBeAnimating = index < 12
    target.blurredRepresentationTarget = Layer()
    _ = animation.targets.add(Weak(target))
}
animation.deliver(frame: Frame(), didLoop: true)
check(targets.reduce(0) { $0 + $1.updates } == 12, "only 12 visible copies receive a frame out of 1000")
check(targets.dropFirst(12).allSatisfy { $0.updates == 0 && $0.blurredRepresentationTarget?.contents == nil }, "hidden and paused targets receive no frame or blur work")
check(targets.prefix(12).allSatisfy { $0.loopUpdates == 1 }, "visible copies retain loop notifications")
let visibleAgain = targets[500]
visibleAgain.updates = 0
visibleAgain.loopUpdates = 0
installStateCallback(target: visibleAgain, itemContext: animation)
visibleAgain.shouldBeAnimating = true
visibleAgain.updateStateCallbacks.copyItems().forEach { $0() }
check(visibleAgain.updates == 1 && visibleAgain.loopUpdates == 0, "reactivated target receives current frame without a false loop")
let initialStatic = MultiAnimationRenderTarget()
animation.updateAddedTarget(target: initialStatic)
check(initialStatic.updates == 1, "initial static target still receives a frame")
let yuva = Frame(); yuva.contentsAsImage = nil; yuva.contentsAsCVPixelBuffer = NSObject()
targets.forEach { $0.updates = 0 }
animation.deliver(frame: yuva, didLoop: false)
check(targets.reduce(0) { $0 + $1.updates } == 13, "pixel-buffer path also skips inactive targets")

typealias AnimationCache = Int
typealias MultiAnimationRenderer = Int
final class Settings { var loopEmoji = true }
final class SharedContext { let energyUsageSettings = Settings() }
final class AccountContext { let sharedContext = SharedContext() }
final class Emoji { let fileId: Int64; init(_ id: Int64) { fileId = id } }
final class InlineStickerItem {
    let emoji: Emoji; let file: Int? = nil; let fontSize: CGFloat = 17
    init(_ id: Int64) { emoji = Emoji(id) }
}
var keyComparisons = 0
final class InlineStickerItemLayer: Layer {
    struct Key: Hashable {
        let id: Int64; let index: Int
        static func == (lhs: Self, rhs: Self) -> Bool {
            keyComparisons += 1
            return lhs.id == rhs.id && lhs.index == rhs.index
        }
    }
    var dynamicColor: UIColor?
    var isVisibleForAnimations = false
    init(context: AccountContext, userLocation: Location, attemptSynchronousLoad: Bool, emoji: Emoji, file: Int?, cache: AnimationCache, renderer: MultiAnimationRenderer, placeholderColor: UIColor, pointSize: CGSize, dynamicColor: UIColor?) {}
}
enum Location { case other }
extension CGRect { var center: CGPoint { CGPoint(x: midX, y: midY) } }
func floorToScreenPixels(_ value: CGFloat) -> CGFloat { floor(value) }
struct EmbeddedItem { var value: Any; var rect: CGRect; var textColor: UIColor = 0; var isHiddenBySpoiler = false }
struct Segment { var embeddedItems: [EmbeddedItem] }
struct ContentItem { var contentOffset: CGPoint }
struct Params { var item: ContentItem }
final class RenderNode { let layer = Layer() }
final class SegmentLayer: Layer {
    var params: Params? = Params(item: ContentItem(contentOffset: .zero))
    let renderNode = RenderNode()
}
final class InteractiveTextNode {
    struct ApplyArguments {}
    var layers = [SegmentLayer()]
    func segmentLayer(index: Int) -> SegmentLayer? { layers[index] }
}
struct InteractiveTextNodeLayout {
    var segments: [Segment]; var displayContentsUnderSpoilers = false
}
struct Transition {
    static let immediate = Transition()
    func updateAlpha(layer: Layer, alpha: CGFloat) { layer.alpha = alpha }
}
struct ListViewItemUpdateAnimation { let transition = Transition() }
final class TextFixture {
    private final class InlineStickerItemLayerData {
        let itemLayer: InlineStickerItemLayer
        var rect = CGRect.zero
        var isHiddenBySpoiler = false
        init(itemLayer: InlineStickerItemLayer) { self.itemLayer = itemLayer }
    }
    private var inlineStickerItemLayers: [InlineStickerItemLayer.Key: InlineStickerItemLayerData] = [:]
    private var enableLooping = true
    private var displayContentsUnderSpoilers: Bool?
    let textNode = InteractiveTextNode()
    // VISIBILITY
    // ITEM_VISIBLE
    // RECONCILE
    func apply(_ items: [EmbeddedItem], _ context: AccountContext) {
        updateInteractiveContents(context: context, cache: 0, renderer: 0,
            textLayout: InteractiveTextNodeLayout(segments: [Segment(embeddedItems: items)]),
            placeholderColor: 0, attemptSynchronousLoad: false, textColor: 0, spoilerEffectColor: 0,
            animation: ListViewItemUpdateAnimation(), applyArguments: InteractiveTextNode.ApplyArguments())
    }
    var playing: Int { inlineStickerItemLayers.values.filter { $0.itemLayer.isVisibleForAnimations }.count }
    var count: Int { inlineStickerItemLayers.count }
}
let context = AccountContext()
let text = TextFixture()
text.visibilityRect = CGRect(x: 0, y: 0, width: 200, height: 100)
text.textNode.layers[0].params = Params(item: ContentItem(contentOffset: CGPoint(x: 17, y: 230)))
var item = EmbeddedItem(value: InlineStickerItem(1), rect: CGRect(x: 20, y: 20, width: 20, height: 20))
text.apply([item], context)
check(text.playing == 1, "vertical content offset uses y, not x")
text.textNode.layers[0].params = Params(item: ContentItem(contentOffset: .zero))
text.apply([], context)
text.apply([item], context)
item.rect.origin.y = 500
text.apply([item], context)
check(text.playing == 0, "reused layer stops after moving outside unchanged viewport")
item.rect.origin.y = 20
text.apply([item], context)
check(text.playing == 1, "reused layer resumes after moving into viewport")
context.sharedContext.energyUsageSettings.loopEmoji = false
text.apply([item], context)
check(text.playing == 0, "energy-saving change stops reused layer")
context.sharedContext.energyUsageSettings.loopEmoji = true
item.isHiddenBySpoiler = true
text.apply([item], context)
check(text.playing == 0, "invisible spoiler content does not animate")
text.visibilityRect = CGRect(x: 0, y: 1, width: 200, height: 100)
check(text.playing == 0, "scrolling does not activate hidden spoiler emoji")
item.isHiddenBySpoiler = false
text.apply([item], context)
check(text.playing == 1, "revealing spoiler resumes emoji")
text.visibilityRect = nil
check(text.playing == 0, "leaving chat stops animation")
let spam = (0..<4096).map { i in EmbeddedItem(value: InlineStickerItem(Int64(i % 5)), rect: CGRect(x: 20, y: CGFloat(i * 25), width: 20, height: 20)) }
text.apply(spam, context)
keyComparisons = 0
text.apply(spam, context)
print("4096-emoji reconciliation key comparisons: \(keyComparisons)")
check(keyComparisons < 100_000, "reconciliation work stays linear for emoji spam")
text.apply([], context)
check(text.count == 0, "removed emoji layers are released")
print("\(checks - failures)/\(checks) checks passed")
if failures != 0 { exit(1) }
