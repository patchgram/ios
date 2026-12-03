// UI stand-ins preserve frames and layout inputs; the production legacy layout computes them.
func floorToScreenPixels(_ value: CGFloat) -> CGFloat { floor(value * 2) / 2 }
enum ItemListRevealOptionLegacyAlignment { case left, right }
struct LegacyLayout {
    let baseSize: CGSize
    let expanded: Bool
    let extendedWidth: CGFloat
}
final class ItemListRevealOptionLegacyItemNode: Node {
    let measuredWidth: CGFloat
    var alignment: ItemListRevealOptionLegacyAlignment?
    var isExpanded = false
    var lastLayout: LegacyLayout?
    init(width: CGFloat) { measuredWidth = width }
    func measure(_ size: CGSize) -> CGSize { CGSize(width: measuredWidth, height: size.height) }
    func resetAnimation() {}
    func updateLayout(isFirst: Bool, isLeft: Bool, baseSize: CGSize, alignment: ItemListRevealOptionLegacyAlignment, isExpanded: Bool, extendedWidth: CGFloat, sideInset: CGFloat, transition: ContainedViewLayoutTransition, additive: Bool, revealFactor: CGFloat, animateIconMovement: Bool) {
        self.alignment = alignment
        self.isExpanded = isExpanded
        self.lastLayout = LegacyLayout(baseSize: baseSize, expanded: isExpanded, extendedWidth: extendedWidth)
    }
}
extension ContainedViewLayoutTransition {
    enum Curve { case easeInOut }
    static func animated(duration: Double, curve: Curve) -> Self { .immediate }
    var isAnimated: Bool { false }
    func updateFrame(node: Node, frame: CGRect, completion: ((Bool) -> Void)? = nil) {
        node.frame = frame
        completion?(true)
    }
}
