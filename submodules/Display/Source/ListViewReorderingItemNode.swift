import Foundation
import UIKit
import AsyncDisplayKit

private func generateShadowImage(mirror: Bool) -> UIImage? {
    return generateImage(CGSize(width: 30.0, height: 45.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        if mirror {
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
        }
        
        context.setShadow(offset: CGSize(width: 0.0, height: 0.0), blur: 18.0, color: UIColor(white: 0.0, alpha: 0.35).cgColor)
        context.setFillColor(UIColor(white: 0.0, alpha: 1.0).cgColor)
        for _ in 0 ..< 1 {
            context.fill(CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: 15.0)))
        }
        context.clear(CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: 15.0)))
    })
}

private final class CopyView: UIView {
    let topShadow: UIImageView
    let bottomShadow: UIImageView
    
    init(frame: CGRect, hasShadow: Bool) {
        self.topShadow = UIImageView()
        self.bottomShadow = UIImageView()
        
        super.init(frame: frame)
        
        if hasShadow {
            self.topShadow.image = generateShadowImage(mirror: true)
            self.bottomShadow.image = generateShadowImage(mirror: false)
        }
        
        self.addSubview(self.topShadow)
        self.addSubview(self.bottomShadow)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public final class ListViewReorderingItemNode: ASDisplayNode {
    public weak var itemNode: ListViewItemNode?
    
    public var currentState: (Int, Int)?
    
    private let copyView: CopyView
    public let initialLocation: CGPoint
    let initialContentFrame: CGRect
    private var offset: CGFloat = 0.0
    
    public init(itemNode: ListViewItemNode, initialLocation: CGPoint, hasShadow: Bool) {
        self.itemNode = itemNode
        // Grouped account cards supply a shadow matching their inset rounded outline.
        self.copyView = CopyView(frame: CGRect(), hasShadow: hasShadow && itemNode.reorderingGroupId == nil)
        let snapshotView = itemNode.snapshotForReordering()
        if itemNode.reorderingGroupId != nil {
            let layer = itemNode.layer.presentation() ?? itemNode.layer
            let contentOrigin = layer.position.y - layer.bounds.height / 2.0 - layer.bounds.minY
            self.initialLocation = CGPoint(x: initialLocation.x, y: contentOrigin + itemNode.bounds.minY)
            self.initialContentFrame = CGRect(x: initialLocation.x, y: contentOrigin, width: itemNode.contentSize.width, height: itemNode.contentSize.height)
            itemNode.layer.removeAnimation(forKey: "reorderingPosition")
        } else {
            self.initialLocation = initialLocation
            self.initialContentFrame = itemNode.apparentContentFrame.offsetBy(dx: initialLocation.x - itemNode.frame.minX, dy: initialLocation.y - itemNode.frame.minY)
        }
        
        super.init()
        
        if let snapshotView = snapshotView {
            snapshotView.frame = CGRect(origin: CGPoint(), size: itemNode.bounds.size)
            snapshotView.bounds.origin = itemNode.bounds.origin
            self.copyView.addSubview(snapshotView)
        }
        self.view.addSubview(self.copyView)
        self.copyView.frame = CGRect(origin: self.initialLocation, size: itemNode.bounds.size)
        
        self.copyView.topShadow.frame = CGRect(origin: CGPoint(x: 0.0, y: -30.0), size: CGSize(width: copyView.bounds.size.width, height: 45.0))
        self.copyView.bottomShadow.frame = CGRect(origin: CGPoint(x: 0.0, y: self.copyView.bounds.size.height - 15.0), size: CGSize(width: self.copyView.bounds.size.width, height: 45.0))
        
        self.copyView.topShadow.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
        self.copyView.bottomShadow.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
    }
    
    public func updateOffset(offset: CGFloat) {
        self.offset = offset
        self.copyView.frame = CGRect(origin: CGPoint(x: initialLocation.x, y: initialLocation.y + offset), size: copyView.bounds.size)
    }
    
    /// The lifted copy's frame, in this node's coordinates.
    public var copyFrame: CGRect {
        return self.copyView.frame
    }

    public func currentOffset() -> CGFloat? {
        return self.initialContentFrame.midY + self.offset
    }
    
    func animateCompletion(completion: @escaping () -> Void) {
        if let itemNode = self.itemNode {
            if itemNode.reorderingGroupId != nil {
                // Group moves have already applied their final layout. Use the content origin,
                // not an insertion animation's apparent height, for a continuous handoff.
                let offset = self.initialContentFrame.minY + self.offset - (itemNode.frame.minY - itemNode.bounds.minY)
                itemNode.isHidden = false
                self.copyView.isHidden = true
                itemNode.animateReorderingOffset(offset)
                itemNode.animateReorderingCompletion()
                completion()
                return
            }
            let offset = itemNode.apparentContentFrame.midY - (self.initialContentFrame.midY + self.offset)
            itemNode.isHidden = false
            self.copyView.isHidden = true
            itemNode.transitionOffset = offset
            itemNode.addTransitionOffsetAnimation(0.0, duration: 0.3 * UIView.animationDurationFactor(), beginAt: CACurrentMediaTime())
            completion()
        } else {
            completion()
        }
    }
}
