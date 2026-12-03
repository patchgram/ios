import Foundation
import UIKit
import Display
import SwiftSignalKit
import Camera

private let pillHeight: CGFloat = 44.0
private let chipSide: CGFloat = 36.0
private let chipSpacing: CGFloat = 2.0
private let pillInset: CGFloat = 4.0
private let accentColor = UIColor(rgb: 0x0a84ff)

private let bubbleHeight: CGFloat = 26.0
private let bubbleSpacing: CGFloat = 6.0
/// How far below the top of the view the pill starts: the value bubble floats in the space above it.
private let pillTopInset: CGFloat = bubbleHeight + bubbleSpacing

/// How much of the scale a step of e (one logarithmic unit) takes up. Sets how far the ruler travels
/// under the finger — the whole .5–9 range of a back camera comes to a bit over one pill's width.
private let pointsPerLogUnit: CGFloat = 160.0
private let tickCenterY: CGFloat = 16.0
private let majorTickHeight: CGFloat = 16.0
private let minorTickHeight: CGFloat = 8.0

private func zoomValueText(_ value: CGFloat, includeMultiplier: Bool) -> String {
    let rounded = (value * 10.0).rounded() / 10.0
    var text: String
    if abs(rounded - rounded.rounded()) < 0.05 {
        text = "\(Int(rounded.rounded()))"
    } else {
        text = String(format: "%.1f", rounded)
        if rounded < 1.0 && text.hasPrefix("0") {
            text = String(text.dropFirst())
        }
    }
    if includeMultiplier {
        text += "×"
    }
    return text
}

/// The zoom control under the round video preview: a pill of the lens presets the active camera
/// actually has, which expands into a ruler covering the whole range between the smallest and the
/// largest factor the device reports.
///
/// The view keeps a fixed frame — the parent sizes it once — and the pill inside it grows and
/// shrinks, so expanding never asks the screen to lay out again.
final class PatchgramVideoZoomView: UIView {
    private final class ChipView: HighlightTrackingButton {
        private let selectionView: UIView

        var pressed: (() -> Void)?

        init() {
            let selectionView = UIView()
            selectionView.backgroundColor = accentColor
            selectionView.isUserInteractionEnabled = false
            self.selectionView = selectionView

            super.init(frame: CGRect(origin: .zero, size: CGSize(width: chipSide, height: chipSide)))

            self.selectionView.layer.cornerRadius = chipSide / 2.0
            if #available(iOS 13.0, *) {
                self.selectionView.layer.cornerCurve = .circular
            }
            self.insertSubview(self.selectionView, at: 0)

            // A scrubbed value lands in the selected chip as well ("1.7×"), which is wider than a
            // bare lens number.
            self.titleLabel?.adjustsFontSizeToFitWidth = true
            self.titleLabel?.minimumScaleFactor = 0.7

            self.addTarget(self, action: #selector(self.handlePress), for: .touchUpInside)
        }

        required init(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func handlePress() {
            self.pressed?()
        }

        func update(text: String, isSelected: Bool, transition: ContainedViewLayoutTransition) {
            self.setAttributedTitle(NSAttributedString(
                string: text,
                font: Font.with(size: isSelected ? 13.0 : 12.0, design: .round, weight: .semibold),
                textColor: .white,
                paragraphAlignment: .center
            ), for: .normal)

            transition.updateAlpha(layer: self.selectionView.layer, alpha: isSelected ? 1.0 : 0.0)
            transition.updateTransformScale(layer: self.layer, scale: isSelected ? 1.0 : 0.82)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            self.selectionView.frame = self.bounds
        }
    }

    private let pillView: BlurredBackgroundView
    private let chipsContainer: UIView
    private let rulerContainer: UIView
    private let bubbleView: UIView
    private let bubbleLabel: UILabel

    private let scaleContainer: UIView
    private let markerView: UIView

    private var chipViews: [ChipView] = []
    private var tickLayers: [CALayer] = []
    private var presetLabels: [UILabel] = []

    private let hapticFeedback = HapticFeedback()

    private var range: Camera.ZoomRange?
    private(set) var value: CGFloat = 1.0
    private var isExpanded = false
    private var isTracking = false
    private var panStartValue: CGFloat?
    private var collapseTimer: SwiftSignalKit.Timer?
    private var lastHapticPreset: CGFloat?

    private var validWidth: CGFloat = 0.0

    /// Reports the multiplier and whether a tap requests a native camera zoom ramp.
    var valueUpdated: ((CGFloat, Bool) -> Void)?

    override init(frame: CGRect) {
        let pillView = BlurredBackgroundView(color: UIColor(rgb: 0x000000, alpha: 0.35))
        pillView.clipsToBounds = true
        pillView.layer.cornerRadius = pillHeight / 2.0
        if #available(iOS 13.0, *) {
            pillView.layer.cornerCurve = .circular
        }
        self.pillView = pillView

        self.chipsContainer = UIView()

        let rulerContainer = UIView()
        rulerContainer.alpha = 0.0
        self.rulerContainer = rulerContainer

        let bubbleView = UIView()
        bubbleView.backgroundColor = accentColor
        bubbleView.layer.cornerRadius = bubbleHeight / 2.0
        bubbleView.alpha = 0.0
        if #available(iOS 13.0, *) {
            bubbleView.layer.cornerCurve = .circular
        }
        self.bubbleView = bubbleView

        self.scaleContainer = UIView()

        let markerView = UIView()
        markerView.backgroundColor = accentColor
        markerView.layer.cornerRadius = 1.5
        self.markerView = markerView

        let bubbleLabel = UILabel()
        bubbleLabel.textColor = .white
        bubbleLabel.font = Font.with(size: 13.0, design: .round, weight: .semibold)
        bubbleLabel.textAlignment = .center
        self.bubbleLabel = bubbleLabel

        super.init(frame: frame)

        self.addSubview(self.pillView)
        self.pillView.addSubview(self.chipsContainer)
        self.pillView.addSubview(self.rulerContainer)
        self.rulerContainer.addSubview(self.scaleContainer)
        self.rulerContainer.addSubview(self.markerView)
        // The bubble hangs above the pill rather than inside it, so it never covers the scale it
        // is pointing at.
        self.addSubview(self.bubbleView)
        self.bubbleView.addSubview(self.bubbleLabel)

        let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.handleTap(_:)))
        self.addGestureRecognizer(tapGestureRecognizer)

        let panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
        self.addGestureRecognizer(panGestureRecognizer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.collapseTimer?.invalidate()
    }

    static func size(width: CGFloat) -> CGSize {
        return CGSize(width: width, height: pillTopInset + pillHeight)
    }

    /// The empty strip the bubble lives in, so the caller can place the pill itself where it wants.
    static var topInset: CGFloat {
        return pillTopInset
    }

    /// Only the pill takes touches — the view itself is as wide as the space it was given, and the
    /// preview behind it has to stay tappable where the pill is not.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.alpha < 0.01 || self.isHidden {
            return nil
        }
        if self.pillView.frame.insetBy(dx: -6.0, dy: -4.0).contains(point) {
            return super.hitTest(point, with: event)
        }
        return nil
    }

    func update(range: Camera.ZoomRange?, width: CGFloat, transition: ContainedViewLayoutTransition) {
        let rangeChanged = self.range != range
        self.range = range
        self.validWidth = width

        if rangeChanged {
            // A different camera is a different range: start it at 1×, which is where the device
            // itself was just reset to.
            self.value = 1.0
            self.isExpanded = false
            self.collapseTimer?.invalidate()
            self.collapseTimer = nil
        }

        guard let range, range.maximum > range.minimum + 0.05 else {
            self.isHidden = true
            return
        }
        self.isHidden = false

        self.updateChips(range: range, transition: rangeChanged ? .immediate : transition)
        self.updateRuler(range: range, width: width, transition: rangeChanged ? .immediate : transition)
        self.updatePill(range: range, width: width, transition: transition)
    }

    private func updatePill(range: Camera.ZoomRange, width: CGFloat, transition: ContainedViewLayoutTransition) {
        let collapsedWidth = CGFloat(range.presets.count) * chipSide + CGFloat(max(0, range.presets.count - 1)) * chipSpacing + pillInset * 2.0
        let pillWidth = self.isExpanded ? width : collapsedWidth
        let pillFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((width - pillWidth) / 2.0), y: pillTopInset), size: CGSize(width: pillWidth, height: pillHeight))

        transition.updateFrame(view: self.pillView, frame: pillFrame)
        self.pillView.update(size: pillFrame.size, cornerRadius: pillHeight / 2.0, transition: transition)

        transition.updateAlpha(layer: self.chipsContainer.layer, alpha: self.isExpanded ? 0.0 : 1.0)
        transition.updateAlpha(layer: self.rulerContainer.layer, alpha: self.isExpanded ? 1.0 : 0.0)
        transition.updateAlpha(layer: self.bubbleView.layer, alpha: self.isExpanded ? 1.0 : 0.0)
    }

    private func updateChips(range: Camera.ZoomRange, transition: ContainedViewLayoutTransition) {
        while self.chipViews.count > range.presets.count {
            self.chipViews.removeLast().removeFromSuperview()
        }
        while self.chipViews.count < range.presets.count {
            let chipView = ChipView()
            let index = self.chipViews.count
            chipView.pressed = { [weak self] in
                self?.chipPressed(index: index)
            }
            self.chipsContainer.addSubview(chipView)
            self.chipViews.append(chipView)
        }

        let selectedIndex = self.selectedPresetIndex(range: range)
        var x = pillInset
        for i in 0 ..< range.presets.count {
            let chipView = self.chipViews[i]
            let isSelected = i == selectedIndex
            let text: String
            if isSelected {
                text = zoomValueText(self.value, includeMultiplier: true)
            } else {
                text = zoomValueText(range.presets[i], includeMultiplier: false)
            }
            chipView.bounds = CGRect(origin: .zero, size: CGSize(width: chipSide, height: chipSide))
            chipView.center = CGPoint(x: x + chipSide / 2.0, y: pillHeight / 2.0)
            chipView.update(text: text, isSelected: isSelected, transition: transition)
            x += chipSide + chipSpacing
        }

        self.chipsContainer.frame = CGRect(origin: .zero, size: CGSize(width: x, height: pillHeight))
    }

    /// The preset the pill highlights: the largest one at or below the current value, so a value
    /// scrubbed between two lenses still reads as belonging to the wider of them.
    private func selectedPresetIndex(range: Camera.ZoomRange) -> Int {
        var result = 0
        for i in 0 ..< range.presets.count {
            if self.value >= range.presets[i] - 0.05 {
                result = i
            }
        }
        return result
    }

    private func updateRuler(range: Camera.ZoomRange, width: CGFloat, transition: ContainedViewLayoutTransition) {
        self.rulerContainer.frame = CGRect(origin: .zero, size: CGSize(width: width, height: pillHeight))

        // The scale is labelled with the lens positions plus the far end, so the ruler says where it
        // stops instead of just running out.
        var scaleValues = range.presets
        if range.maximum > (range.presets.max() ?? 1.0) * 1.5 {
            scaleValues.append((range.maximum * 10.0).rounded() / 10.0)
        }
        let presetPositions = scaleValues.map { self.contentPosition(for: $0, range: range) }

        // Long ticks sit exactly under their label and the short ones divide each gap evenly. Laying
        // the halves out per segment rather than across the whole track is what keeps a hole from
        // opening next to a long tick where a short one was moved aside.
        let tickSpacing: CGFloat = 7.0
        var ticks: [(x: CGFloat, isMajor: Bool)] = []
        for i in 0 ..< presetPositions.count {
            ticks.append((presetPositions[i], true))
            if i + 1 < presetPositions.count {
                let gap = presetPositions[i + 1] - presetPositions[i]
                let count = max(0, Int((gap / tickSpacing).rounded()) - 1)
                if count > 0 {
                    let step = gap / CGFloat(count + 1)
                    for j in 1 ... count {
                        ticks.append((presetPositions[i] + CGFloat(j) * step, false))
                    }
                }
            }
        }

        while self.tickLayers.count > ticks.count {
            self.tickLayers.removeLast().removeFromSuperlayer()
        }
        while self.tickLayers.count < ticks.count {
            let tickLayer = CALayer()
            tickLayer.cornerRadius = 1.0
            self.scaleContainer.layer.insertSublayer(tickLayer, at: 0)
            self.tickLayers.append(tickLayer)
        }
        for i in 0 ..< ticks.count {
            let tickLayer = self.tickLayers[i]
            let height = ticks[i].isMajor ? majorTickHeight : minorTickHeight
            tickLayer.backgroundColor = UIColor(white: 1.0, alpha: ticks[i].isMajor ? 0.85 : 0.4).cgColor
            tickLayer.frame = CGRect(origin: CGPoint(x: ticks[i].x - 1.0, y: tickCenterY - height / 2.0), size: CGSize(width: 2.0, height: height))
        }

        while self.presetLabels.count > scaleValues.count {
            self.presetLabels.removeLast().removeFromSuperview()
        }
        while self.presetLabels.count < scaleValues.count {
            let label = UILabel()
            label.textColor = UIColor(white: 1.0, alpha: 0.65)
            label.font = Font.with(size: 10.0, design: .round, weight: .semibold)
            label.textAlignment = .center
            self.scaleContainer.addSubview(label)
            self.presetLabels.append(label)
        }
        for i in 0 ..< scaleValues.count {
            let label = self.presetLabels[i]
            label.text = zoomValueText(scaleValues[i], includeMultiplier: false)
            label.sizeToFit()
            label.bounds = CGRect(origin: .zero, size: label.bounds.size)
            label.center = CGPoint(x: presetPositions[i], y: 33.0)
        }

        // The scale is what moves: it slides so that the current value sits under the marker, which
        // stays in the middle of the pill along with the value bubble above it.
        let contentWidth = self.contentWidth(range: range)
        transition.updateFrame(view: self.scaleContainer, frame: CGRect(
            origin: CGPoint(x: width / 2.0 - self.contentPosition(for: self.value, range: range), y: 0.0),
            size: CGSize(width: contentWidth, height: pillHeight)
        ))

        self.markerView.frame = CGRect(
            origin: CGPoint(x: width / 2.0 - 1.5, y: tickCenterY - (majorTickHeight + 4.0) / 2.0),
            size: CGSize(width: 3.0, height: majorTickHeight + 4.0)
        )

        self.bubbleLabel.text = zoomValueText(self.value, includeMultiplier: true)
        self.bubbleLabel.sizeToFit()
        let bubbleWidth = max(44.0, self.bubbleLabel.bounds.width + 18.0)
        let bubbleFrame = CGRect(
            origin: CGPoint(x: floorToScreenPixels(width / 2.0 - bubbleWidth / 2.0), y: 0.0),
            size: CGSize(width: bubbleWidth, height: bubbleHeight)
        )
        self.bubbleView.frame = bubbleFrame
        self.bubbleLabel.center = CGPoint(x: bubbleFrame.width / 2.0, y: bubbleFrame.height / 2.0)
    }

    /// Distance along the scale, in points. Logarithmic, so a step between two lens positions takes
    /// the same room whether it is 0.5 → 1 or 3 → 6.
    private func contentPosition(for value: CGFloat, range: Camera.ZoomRange) -> CGFloat {
        let clamped = max(range.minimum, min(range.maximum, value))
        return (log(clamped) - log(range.minimum)) * pointsPerLogUnit
    }

    private func contentWidth(range: Camera.ZoomRange) -> CGFloat {
        return max(1.0, (log(range.maximum) - log(range.minimum)) * pointsPerLogUnit)
    }

    private func value(atContentPosition position: CGFloat, range: Camera.ZoomRange) -> CGFloat {
        let clamped = max(0.0, min(self.contentWidth(range: range), position))
        return exp(log(range.minimum) + clamped / pointsPerLogUnit)
    }

    private func chipPressed(index: Int) {
        guard let range = self.range, index < range.presets.count else {
            return
        }
        if index == self.selectedPresetIndex(range: range) && abs(range.presets[index] - self.value) < 0.05 {
            self.setExpanded(true)
        } else {
            self.hapticFeedback.tap()
            self.setValue(range.presets[index], notify: true, transition: .animated(duration: 0.2, curve: .easeInOut), ramp: true)
            self.scheduleCollapse()
        }
    }

    @objc private func handleTap(_ gestureRecognizer: UITapGestureRecognizer) {
        guard let range = self.range else {
            return
        }
        let location = gestureRecognizer.location(in: self)
        if self.isExpanded {
            // Where the scale was tapped, brought to the middle.
            let contentPosition = location.x - self.scaleContainer.frame.minX
            self.setValue(self.value(atContentPosition: contentPosition, range: range), notify: true, transition: .animated(duration: 0.2, curve: .easeInOut), ramp: true)
            self.scheduleCollapse()
        } else if !self.pillView.frame.contains(location) {
            self.setExpanded(false)
        }
    }

    @objc private func handlePan(_ gestureRecognizer: UIPanGestureRecognizer) {
        guard let range = self.range else {
            return
        }
        switch gestureRecognizer.state {
        case .began:
            // Nothing collapses under a finger that is still on the control: a long scrub used to
            // run out the timer and leave the pill closed while the drag went on changing the zoom.
            self.isTracking = true
            self.collapseTimer?.invalidate()
            self.collapseTimer = nil
            self.panStartValue = self.value
            if !self.isExpanded {
                self.setExpanded(true)
            }
        case .changed:
            // The finger drags the scale, so pulling it left brings the larger values under the
            // marker: the travelled distance is subtracted from where the scale started.
            let startValue = self.panStartValue ?? self.value
            let translation = gestureRecognizer.translation(in: self).x
            let contentPosition = self.contentPosition(for: startValue, range: range) - translation
            self.setValue(self.value(atContentPosition: contentPosition, range: range), notify: true, transition: .immediate)
        case .ended, .cancelled, .failed:
            self.isTracking = false
            self.panStartValue = nil
            self.scheduleCollapse()
        default:
            break
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard self.isExpanded != expanded else {
            return
        }
        self.isExpanded = expanded
        if expanded {
            self.scheduleCollapse()
        } else {
            self.collapseTimer?.invalidate()
            self.collapseTimer = nil
        }
        self.update(range: self.range, width: self.validWidth, transition: .animated(duration: 0.3, curve: .spring))
    }

    private func scheduleCollapse() {
        self.collapseTimer?.invalidate()
        self.collapseTimer = nil
        guard !self.isTracking else {
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 2.0, repeat: false, completion: { [weak self] in
            self?.setExpanded(false)
        }, queue: Queue.mainQueue())
        self.collapseTimer = timer
        timer.start()
    }

    func setValue(_ value: CGFloat, notify: Bool, transition: ContainedViewLayoutTransition, ramp: Bool = false) {
        guard let range = self.range else {
            return
        }
        let clamped = max(range.minimum, min(range.maximum, value))
        guard abs(clamped - self.value) > 0.001 else {
            return
        }
        self.value = clamped

        // A light tap when the value crosses a lens position, the way the system control does it.
        var crossedPreset: CGFloat?
        for preset in range.presets where abs(preset - clamped) < 0.03 {
            crossedPreset = preset
        }
        if let crossedPreset {
            if self.lastHapticPreset != crossedPreset {
                self.lastHapticPreset = crossedPreset
                self.hapticFeedback.tap()
            }
        } else {
            self.lastHapticPreset = nil
        }

        if notify {
            self.valueUpdated?(clamped, ramp)
        }
        self.update(range: range, width: self.validWidth, transition: transition)
    }
}
