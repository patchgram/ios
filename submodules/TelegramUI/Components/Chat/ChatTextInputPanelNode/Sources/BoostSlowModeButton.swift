import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import SwiftSignalKit
import ChatPresentationInterfaceState
import AnimatedCountLabelNode
import TelegramStringFormatting
import PatchgramDesignCore

private func generateClearImage(color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 17.0, height: 17.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
        context.setBlendMode(.copy)
        context.setStrokeColor(UIColor.clear.cgColor)
        context.setLineCap(.round)
        context.setLineWidth(1.66)
        context.move(to: CGPoint(x: 6.0, y: 6.0))
        context.addLine(to: CGPoint(x: 11.0, y: 11.0))
        context.strokePath()
        context.move(to: CGPoint(x: size.width - 6.0, y: 6.0))
        context.addLine(to: CGPoint(x: size.width - 11.0, y: 11.0))
        context.strokePath()
    })
}


final class BoostSlowModeButton: HighlightTrackingButtonNode {
    // slowmodeState goes stale at expiry: it stays non-nil until the server refreshes the cached
    // data (or the chat is re-entered), so activeness must be decided against the wall clock.
    // The layout gate uses this to drop the button entirely once the countdown has run out —
    // otherwise the stale state keeps re-showing it at 0:00 and layout passes fight the timer.
    static func remainingTime(of slowmodeState: ChatSlowmodeState) -> CGFloat {
        switch slowmodeState.variant {
        case let .timestamp(validUntilTimestamp):
            return CGFloat(validUntilTimestamp) - CGFloat(Date().timeIntervalSince1970)
        case .pendingMessages:
            return CGFloat(slowmodeState.timeout)
        }
    }

    let containerNode: ASDisplayNode
    let backgroundNode: ASImageNode
    let textNode: ImmediateAnimatedCountLabelNode
    let iconNode: ASImageNode
    
    private var updateTimer: SwiftSignalKit.Timer?
    
    var requestUpdate: () -> Void = {}
    
    override init(pointerStyle: PointerStyle? = nil) {
        self.containerNode = ASDisplayNode()
        
        self.backgroundNode = ASImageNode()
        self.backgroundNode.displaysAsynchronously = false
        self.backgroundNode.clipsToBounds = true
        self.backgroundNode.image = generateGradientImage(size: CGSize(width: 100.0, height: 2.0), scale: 1.0, colors: [UIColor(rgb: 0x9076ff), UIColor(rgb: 0xbc6de8)], locations: [0.0, 1.0], direction: .horizontal)
        
        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        self.iconNode.image = generateClearImage(color: .white)
        
        self.textNode = ImmediateAnimatedCountLabelNode()
        self.textNode.alwaysOneDirection = true
        self.textNode.isUserInteractionEnabled = false
        
        super.init(pointerStyle: pointerStyle)
        
        self.addSubnode(self.containerNode)
        self.containerNode.addSubnode(self.backgroundNode)
        self.containerNode.addSubnode(self.iconNode)
        self.containerNode.addSubnode(self.textNode)
        
        self.highligthedChanged = { [weak self] highlighted in
            if let self {
                if highlighted {
                    self.containerNode.layer.animateScale(from: 1.0, to: 0.75, duration: 0.4, removeOnCompletion: false)
                } else if let presentationLayer = self.containerNode.layer.presentation() {
                    self.containerNode.layer.animateScale(from: CGFloat((presentationLayer.value(forKeyPath: "transform.scale.y") as? NSNumber)?.floatValue ?? 1.0), to: 1.0, duration: 0.25, removeOnCompletion: false)
                }
            }
        }
    }
        
    func update(size: CGSize, interfaceState: ChatPresentationInterfaceState) -> CGSize {
        var text = ""
        if let slowmodeState = interfaceState.slowmodeState {
            let relativeTimestamp = BoostSlowModeButton.remainingTime(of: slowmodeState)

            self.updateTimer?.invalidate()

            // 12.0 leaves the text empty once the countdown goes negative (the state itself is
            // stale by then) and schedules no further tick; showing "0:00" here re-widens the
            // capsule and resurrects the hidden button.
            if relativeTimestamp >= 0.0 {
                text = stringForDuration(Int32(relativeTimestamp))

                self.updateTimer = SwiftSignalKit.Timer(timeout: 1.0 / 60.0, repeat: false, completion: { [weak self] in
                    self?.requestUpdate()
                }, queue: .mainQueue())
                self.updateTimer?.start()
            }
        } else {
            self.updateTimer?.invalidate()
            self.updateTimer = nil
        }
        
        let font = Font.with(size: 15.0, design: .round, weight: .semibold, traits: [.monospacedNumbers])
        let textColor = UIColor.white
        
        var segments: [AnimatedCountLabelNode.Segment] = []
        var textCount = 0
        
        for char in text {
            if let intValue = Int(String(char)) {
                segments.append(.number(intValue, NSAttributedString(string: String(char), font: font, textColor: textColor)))
            } else {
                segments.append(.text(textCount, NSAttributedString(string: String(char), font: font, textColor: textColor)))
                textCount += 1
            }
        }
        self.textNode.segments = segments
        
        let textSize = self.textNode.updateLayout(size: CGSize(width: 200.0, height: 100.0), animated: true)
        // The capsule matches the send-button diameter of its era; the old bar's is smaller.
        let capsuleHeight: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 33.0 : 40.0
        let totalSize = CGSize(width: textSize.width > 0.0 ? textSize.width + 38.0 : capsuleHeight, height: capsuleHeight)
        
        self.containerNode.bounds = CGRect(origin: .zero, size: totalSize)
        self.containerNode.position = CGPoint(x: totalSize.width / 2.0, y: totalSize.height / 2.0)
        self.backgroundNode.frame = CGRect(origin: .zero, size: totalSize)
        self.backgroundNode.cornerRadius = totalSize.height / 2.0
        self.textNode.frame = CGRect(origin: CGPoint(x: 9.0, y: floorToScreenPixels((totalSize.height - textSize.height) / 2.0)), size: textSize)
        if let icon = self.iconNode.image {
            self.iconNode.frame = CGRect(origin: CGPoint(x: totalSize.width - icon.size.width - 7.0, y: floorToScreenPixels((totalSize.height - icon.size.height) / 2.0)), size: icon.size)
        }
        return totalSize
    }
}
