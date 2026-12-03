import Foundation
import SwiftSignalKit
import UIKit

/// A session-only visual experiment. Model-layer values and persisted settings are never changed.
final class PatchgramBadTripMode {
    static let shared = PatchgramBadTripMode()
    private let enabledPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private(set) var isEnabled = false
    var signal: Signal<Bool, NoError> { return self.enabledPromise.get() }
    private var timer: Foundation.Timer?
    private var motionEpoch: CFTimeInterval = 0
    private var backgroundObserver: NSObjectProtocol?
    private let animatedLayers = NSHashTable<CALayer>.weakObjects()
    private let washes = NSMapTable<UIWindow, CAGradientLayer>.weakToStrongObjects()
    private let motionKey = "patchgram.badTrip.motion"
    private let colorKey = "patchgram.badTrip.color"

    private init() {
        self.backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setEnabled(false)
        }
    }

    func setEnabled(_ enabled: Bool) {
        precondition(Thread.isMainThread)
        guard self.isEnabled != enabled else { return }
        self.isEnabled = enabled
        self.timer?.invalidate()
        self.timer = nil
        if enabled {
            self.motionEpoch = CACurrentMediaTime()
            self.refresh()
            let timer = Foundation.Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.refresh() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            for layer in self.animatedLayers.allObjects {
                layer.removeAnimation(forKey: self.motionKey)
                layer.removeAnimation(forKey: self.colorKey)
            }
            self.animatedLayers.removeAllObjects()
            for wash in self.washes.objectEnumerator()?.allObjects as? [CAGradientLayer] ?? [] { wash.removeFromSuperlayer() }
            self.washes.removeAllObjects()
        }
        self.enabledPromise.set(enabled)
    }

    private func refresh() {
        guard self.isEnabled else { return }
        // Only app content windows; never animate the system keyboard or text effects windows.
        let windows = UIApplication.shared.windows.filter { !$0.isHidden && $0.rootViewController != nil && $0.windowLevel == .normal }
        for window in windows {
            self.animate(layer: window.layer, root: true)
            let wash: CAGradientLayer
            if let current = self.washes.object(forKey: window) {
                wash = current
            } else {
                wash = CAGradientLayer()
                wash.name = "patchgram.badTrip.wash"
                wash.opacity = 0.3
                wash.startPoint = CGPoint(x: 0, y: 0)
                wash.endPoint = CGPoint(x: 1, y: 1)
                let palettes: [[CGColor]] = (0 ..< 5).map { step in
                    (0 ..< 3).map { index in
                        UIColor(hue: CGFloat((step + index * 2) % 5) / 5, saturation: 1, brightness: 1, alpha: 1).cgColor
                    }
                }
                wash.colors = palettes[0]
                let animation = CAKeyframeAnimation(keyPath: "colors")
                animation.values = palettes + [palettes[0]]
                animation.duration = 12
                animation.repeatCount = .infinity
                animation.timingFunctions = (0 ..< 5).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
                wash.add(animation, forKey: self.colorKey)
                self.washes.setObject(wash, forKey: window)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            wash.frame = window.bounds
            window.layer.addSublayer(wash)
            CATransaction.commit()
        }
    }

    private func animate(layer: CALayer, root: Bool = false) {
        guard layer.name != "patchgram.badTrip.wash", !layer.isHidden, layer.opacity > 0 else { return }
        let children = layer.sublayers ?? []
        // Animate visual leaves independently, avoiding compounded transforms of nested containers.
        if !root && (layer.contents != nil || children.isEmpty) && layer.bounds.width >= 8 && layer.bounds.height >= 8 {
            if layer.animation(forKey: self.motionKey) == nil {
                let motion = CAKeyframeAnimation(keyPath: "transform")
                // A shared clock and screen-space phase make the motion travel through
                // neighbouring elements as a wave instead of unrelated random jumps.
                let center = layer.convert(CGPoint(x: layer.bounds.midX, y: layer.bounds.midY), to: nil)
                let phase = center.y / 170 + center.x / 290
                let values: [NSValue] = (0 ... 120).map { index in
                    let time = CGFloat(index) / 120 * 2 * .pi
                    let wave = sin(time - phase)
                    let crossWave = sin(time * 2 - phase * 0.7)
                    var transform = CATransform3DMakeTranslation(32 * wave + 10 * crossWave, 25 * cos(time - phase * 0.85), 0)
                    transform = CATransform3DRotate(transform, 0.16 * sin(time - phase + 0.6), 0, 0, 1)
                    transform = CATransform3DScale(transform, 1 + 0.27 * wave, 1 + 0.23 * sin(time - phase + 1.2), 1)
                    return NSValue(caTransform3D: transform)
                }
                motion.values = values
                motion.duration = 6
                motion.calculationMode = .linear
                motion.beginTime = layer.convertTime(self.motionEpoch, from: nil)
                motion.repeatCount = .infinity
                motion.isAdditive = true
                layer.add(motion, forKey: self.motionKey)
                self.animatedLayers.add(layer)
            }
        }
        if !root, layer.bounds.width > 0, layer.bounds.height > 0, let original = layer.backgroundColor, original.alpha > 0.8, layer.animation(forKey: self.colorKey) == nil {
            let colors = CAKeyframeAnimation(keyPath: "backgroundColor")
            let hue = CGFloat.random(in: 0 ... 1)
            colors.values = [original] + (0 ..< 4).map { index in
                UIColor(hue: (hue + CGFloat(index) * 0.23).truncatingRemainder(dividingBy: 1), saturation: 1, brightness: 1, alpha: original.alpha).cgColor
            } + [original]
            colors.duration = Double.random(in: 5 ... 8)
            colors.timingFunctions = (0 ..< 5).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
            colors.repeatCount = .infinity
            layer.add(colors, forKey: self.colorKey)
            self.animatedLayers.add(layer)
        }
        for child in children { self.animate(layer: child) }
    }
}
