import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PatchgramDesignCore

/// The native Liquid Glass slider; the conversation is rendered by ThemeSettingsChatPreviewItem.
final class PatchgramLiquidGlassItem: ListViewItem, ItemListItem {
    // The slider draws its own capsule and must not extend the preceding switch block.
    var isAlwaysPlain: Bool { true }

    let presentationData: PresentationData
    let level: Double
    let enabled: Bool
    let sectionId: ItemListSectionId
    let updated: (Double, Bool) -> Void

    init(presentationData: PresentationData, level: Double, enabled: Bool, sectionId: ItemListSectionId, updated: @escaping (Double, Bool) -> Void) {
        self.presentationData = presentationData
        self.level = level
        self.enabled = enabled
        self.sectionId = sectionId
        self.updated = updated
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        // UIKit controls must be created on the main thread.
        Queue.mainQueue().async {
            let node = PatchgramLiquidGlassItemNode()
            let layout = node.update(item: self, params: params)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in }) })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? PatchgramLiquidGlassItemNode else { return }
            let layout = node.update(item: self, params: params)
            completion(layout, { _ in })
        }
    }
}

/// Snap the displayed value while measuring the finger independently. Using the snapped thumb
/// as the next gesture origin would trap slow drags at the midpoint.
private final class PatchgramGlassSlider: UISlider {
    private var trackingStartX: CGFloat = 0.0
    private var trackingStartValue: Float = 0.0
    private var snapped = false
    private let feedback = UISelectionFeedbackGenerator()

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let result = super.beginTracking(touch, with: event)
        trackingStartX = touch.location(in: self).x
        trackingStartValue = value
        snapped = abs(value - 0.5) < 0.001
        feedback.prepare()
        return result
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let track = trackRect(forBounds: bounds)
        let first = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
        let last = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
        let travel = last - first
        guard abs(travel) > 1.0 else { return false }
        let raw = min(1.0, max(0.0, trackingStartValue + Float((touch.location(in: self).x - trackingStartX) / travel)))
        let nearCenter = abs(raw - 0.5) < (snapped ? 0.045 : 0.025)
        if nearCenter && !snapped { feedback.selectionChanged() }
        snapped = nearCenter
        value = nearCenter ? 0.5 : (raw * 100.0).rounded() / 100.0
        sendActions(for: .valueChanged)
        return true
    }
}

private final class PatchgramLiquidGlassItemNode: ListViewItemNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let sliderContainer = UIView()
    private let slider = PatchgramGlassSlider()
    private var item: PatchgramLiquidGlassItem?

    init() {
        super.init(layerBacked: false)
        view.addSubview(sliderContainer)
        sliderContainer.addSubview(slider)
        slider.minimumValue = 0.0
        slider.maximumValue = 1.0
        slider.isContinuous = true
        slider.disablesInteractiveTransitionGestureRecognizer = true
        let config = UIImage.SymbolConfiguration(pointSize: 19.0, weight: .regular)
        // These are the symbols used by iOS Settings' Liquid Glass control.
        slider.minimumValueImage = UIImage(systemName: "capsule.on.rectangle.liquid.glass", withConfiguration: config) ?? UIImage(systemName: "rectangle.on.rectangle", withConfiguration: config)
        slider.maximumValueImage = UIImage(systemName: "capsule.on.rectangle.fill", withConfiguration: config) ?? UIImage(systemName: "rectangle.on.rectangle.fill", withConfiguration: config)
        if #available(iOS 26.0, *) {
            slider.trackConfiguration = .init(allowsTickValuesOnly: false, neutralValue: 0.0, ticks: [.init(position: 0.0), .init(position: 0.5), .init(position: 1.0)])
        }
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    func update(item: PatchgramLiquidGlassItem, params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        self.item = item
        let data = item.presentationData
        let theme = data.theme
        let inset = params.leftInset + 16.0
        let width = max(1.0, params.width - inset - params.rightInset - 16.0)
        sliderContainer.frame = CGRect(x: inset, y: 6.0, width: width, height: 52.0)
        sliderContainer.layer.cornerRadius = 26.0
        sliderContainer.backgroundColor = theme.list.itemBlocksBackgroundColor
        slider.frame = CGRect(x: 14.0, y: 4.0, width: max(1.0, width - 28.0), height: 44.0)
        slider.overrideUserInterfaceStyle = theme.overallDarkAppearance ? .dark : .light
        slider.tintColor = theme.list.itemSecondaryTextColor
        slider.minimumTrackTintColor = theme.list.itemSecondaryTextColor.withAlphaComponent(0.25)
        slider.maximumTrackTintColor = slider.minimumTrackTintColor
        slider.thumbTintColor = .white
        slider.isEnabled = item.enabled
        slider.accessibilityLabel = patchgramLocalized("Liquid Glass")
        slider.accessibilityHint = patchgramLocalized("Clear on the left, tinted on the right. The slider snaps to the center.")
        if !slider.isTracking { slider.value = Float(item.level) }
        updateAccessibilityValue()
        let height = sliderContainer.frame.maxY + 10.0
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: height), insets: .zero)
    }

    private func updateAccessibilityValue() {
        slider.accessibilityValue = "\(Int((slider.value * 100.0).rounded()))%"
    }

    @objc private func sliderChanged() {
        updateAccessibilityValue()
        item?.updated(Double(slider.value), !slider.isTracking)
    }

    @objc private func sliderEnded() {
        item?.updated(Double(slider.value), true)
    }
}
