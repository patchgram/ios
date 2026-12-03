import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import ContextUI
import PatchgramDesignCore

// Patchgram "Custom pitch": a draggable slider inside the record-button context menu that changes the
// live call voice pitch. Value is an integer -10...10 (0 = neutral). Modeled on VoiceChatVolumeContextItem.
final class PatchgramCallPitchContextItem: ContextMenuCustomItem {
    private let value: Int32
    private let valueChanged: (Int32) -> Void

    init(value: Int32, valueChanged: @escaping (Int32) -> Void) {
        self.value = value
        self.valueChanged = valueChanged
    }

    func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return PatchgramCallPitchContextItemNode(presentationData: presentationData, value: self.value, valueChanged: self.valueChanged)
    }
}

private let textFont = Font.regular(17.0)
private let pitchMin: CGFloat = -10.0
private let pitchMax: CGFloat = 10.0

private func patchgramPitchLabel(_ value: Int) -> String {
    let clamped = max(-10, min(10, value))
    let title = patchgramLocalized("Pitch")
    return clamped > 0 ? "\(title)  +\(clamped)" : "\(title)  \(clamped)"
}

private final class PatchgramCallPitchContextItemNode: ASDisplayNode, ContextMenuCustomNode {
    private var presentationData: PresentationData

    private let backgroundTextNode: ImmediateTextNode
    private let foregroundNode: ASDisplayNode
    private let foregroundTextNode: ImmediateTextNode

    // Continuous position while dragging; the reported value is its rounded integer.
    private var pitchPosition: CGFloat
    private var reportedValue: Int32

    let needsPadding: Bool = false

    private let valueChanged: (Int32) -> Void
    private let hapticFeedback = HapticFeedback()

    init(presentationData: PresentationData, value: Int32, valueChanged: @escaping (Int32) -> Void) {
        self.presentationData = presentationData
        self.pitchPosition = CGFloat(max(-10, min(10, value)))
        self.reportedValue = max(-10, min(10, value))
        self.valueChanged = valueChanged

        self.backgroundTextNode = ImmediateTextNode()
        self.backgroundTextNode.isUserInteractionEnabled = false
        self.backgroundTextNode.displaysAsynchronously = false
        self.backgroundTextNode.textAlignment = .left

        self.foregroundNode = ASDisplayNode()
        self.foregroundNode.clipsToBounds = true
        self.foregroundNode.backgroundColor = UIColor(rgb: 0xffffff)
        self.foregroundNode.isUserInteractionEnabled = false

        self.foregroundTextNode = ImmediateTextNode()
        self.foregroundTextNode.isUserInteractionEnabled = false
        self.foregroundTextNode.displaysAsynchronously = false
        self.foregroundTextNode.textAlignment = .left

        super.init()

        self.isUserInteractionEnabled = true

        self.addSubnode(self.backgroundTextNode)
        self.addSubnode(self.foregroundNode)
        self.foregroundNode.addSubnode(self.foregroundTextNode)
    }

    override func didLoad() {
        super.didLoad()
        self.view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:))))
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }

    func updateTheme(presentationData: PresentationData) {
        self.presentationData = presentationData
        self.updateValue()
    }

    private func updateValue(transition: ContainedViewLayoutTransition = .immediate) {
        let width = self.frame.width
        // Map -10...10 to 0...1 for the fill.
        let fill = (self.pitchPosition - pitchMin) / (pitchMax - pitchMin)
        transition.updateFrameAdditive(node: self.foregroundNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: fill * width, height: self.frame.height)))

        let label = patchgramPitchLabel(Int(self.pitchPosition.rounded()))
        self.backgroundTextNode.attributedText = NSAttributedString(string: label, font: textFont, textColor: UIColor(rgb: 0xffffff))
        self.foregroundTextNode.attributedText = NSAttributedString(string: label, font: textFont, textColor: UIColor(rgb: 0x000000))
        let _ = self.backgroundTextNode.updateLayout(CGSize(width: 200.0, height: .greatestFiniteMagnitude))
        let _ = self.foregroundTextNode.updateLayout(CGSize(width: 200.0, height: .greatestFiniteMagnitude))
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        let height: CGFloat = 45.0
        let leftInset: CGFloat = 16.0
        // Size the text frame for the WIDEST possible label so no value gets clipped as the user drags
        // (the frame is fixed once here, while the shown value changes in updateValue).
        let labelSizes = (-10 ... 10).map { value in
            return (patchgramPitchLabel(value) as NSString).size(withAttributes: [.font: textFont])
        }
        let textWidth = ceil(labelSizes.map(\.width).max() ?? 0.0) + 2.0
        let textHeight = ceil(labelSizes.map(\.height).max() ?? 0.0)
        let width = max(height * 4.0, leftInset + textWidth + 40.0)

        return (CGSize(width: width, height: height), { size, transition in
            let textFrame = CGRect(origin: CGPoint(x: leftInset, y: floor((size.height - textHeight) / 2.0)), size: CGSize(width: textWidth, height: textHeight))
            transition.updateFrameAdditive(node: self.backgroundTextNode, frame: textFrame)
            transition.updateFrameAdditive(node: self.foregroundTextNode, frame: textFrame)
            self.updateValue(transition: transition)
        })
    }

    private func reportIfChanged() {
        let newValue = Int32(max(-10.0, min(10.0, self.pitchPosition.rounded())))
        if newValue != self.reportedValue {
            self.reportedValue = newValue
            self.hapticFeedback.impact(.soft)
            self.valueChanged(newValue)
        }
    }

    @objc private func panGesture(_ gestureRecognizer: UIPanGestureRecognizer) {
        switch gestureRecognizer.state {
        case .changed:
            let translation = gestureRecognizer.translation(in: gestureRecognizer.view).x
            let delta = translation / max(1.0, self.bounds.width) * (pitchMax - pitchMin)
            self.pitchPosition = max(pitchMin, min(pitchMax, self.pitchPosition + delta))
            gestureRecognizer.setTranslation(CGPoint(), in: gestureRecognizer.view)
            self.updateValue()
            self.reportIfChanged()
        case .ended:
            self.pitchPosition = self.pitchPosition.rounded()
            self.updateValue()
            self.reportIfChanged()
        default:
            break
        }
    }

    @objc private func tapGesture(_ gestureRecognizer: UITapGestureRecognizer) {
        let location = gestureRecognizer.location(in: gestureRecognizer.view)
        let fill = max(0.0, min(1.0, location.x / max(1.0, self.bounds.width)))
        self.pitchPosition = (pitchMin + fill * (pitchMax - pitchMin)).rounded()
        self.updateValue()
        self.reportIfChanged()
    }

    func canBeHighlighted() -> Bool {
        return false
    }

    func updateIsHighlighted(isHighlighted: Bool) {
    }

    func performAction() {
    }
}

final class PatchgramCallPitchContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}
