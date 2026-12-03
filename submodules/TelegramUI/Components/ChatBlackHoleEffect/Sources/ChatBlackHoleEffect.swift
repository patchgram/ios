import Foundation
import UIKit
import Display
import MeshTransform

/// A transient visual overlay. Deletion and Undo remain entirely owned by the caller.
public final class ChatBlackHoleEffect: UIView {
    private let canvas = UIView()
    private let backdrop = UIView()
    private let backdropContent = UIView()
    private var hasBackdrop = false
    private let halo = CAGradientLayer()
    private let aperture = CALayer()
    private let accretion: BlackHoleAccretionLayer
    private let particles: BlackHoleParticlesLayer
    private let target: CGPoint
    private let geometry: BlackHoleGeometry
    private var sourceMasks: [BlackHoleSourceMask] = []
    private var observers: [NSObjectProtocol] = []
    private let initialSize: CGSize
    private var finished = false
    private var usesMesh = true

    /// Captures only visible content, in host coordinates, before the caller removes it.
    /// Empty areas pass all touches through, including the existing Undo button.
    public static func play(sources: [UIView], in host: UIView, clippingRect: CGRect? = nil, hideSources: Bool = true) -> ChatBlackHoleEffect? {
        precondition(Thread.isMainThread)
        // UIView.window is nil on UIWindow itself. Most callers deliberately attach the effect
        // directly to their window, so resolve that container before checking source membership.
        guard let window = (host as? UIWindow) ?? host.window else { return nil }
        guard UIApplication.shared.applicationState == .active, !UIAccessibility.isReduceMotionEnabled,
              host.bounds.width > 0, host.bounds.height > 0 else { return nil }
        let clip = host.bounds.intersection(clippingRect ?? host.bounds)
        var candidates: [(view: UIView, rect: CGRect)] = []
        var seen = Set<ObjectIdentifier>()
        for source in sources.prefix(64) {
            guard seen.insert(ObjectIdentifier(source)).inserted,
                  source.window === window, !source.isHidden, source.alpha > 0,
                  source.bounds.width > 0, source.bounds.height > 0,
                  source.bounds.width <= host.bounds.width * 2,
                  source.bounds.height <= host.bounds.height * 2 else { continue }
            var visible = source.convert(source.bounds, to: host).intersection(clip)
            var ancestor: UIView? = source
            while let view = ancestor, view !== host {
                if view.isHidden || view.alpha <= 0.01 { visible = .null; break }
                if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: host)) }
                ancestor = view.superview
            }
            guard !visible.isNull, visible.width > 1, visible.height > 1 else { continue }
            candidates.append((source, visible))
        }
        // An offscreen caller must not cancel a valid effect transferred from another controller.
        guard !candidates.isEmpty else { return nil }
        self.cancel(in: host)
        let topInset = host.safeAreaInsets.top
        // On a Dynamic Island phone the hole grows out of the island and shrinks back into it, so the
        // system's own black capsule hides where ours starts and ends.
        let screen = window.screen
        let hostOnScreen = host.convert(host.bounds, to: nil)
        let hasIsland = UIDevice.current.userInterfaceIdiom == .phone && topInset >= 54.0 && abs(hostOnScreen.minY) < 0.5 && abs(hostOnScreen.width - screen.bounds.width) < 0.5 && screen.bounds.height > screen.bounds.width
        let target: CGPoint
        let restingSize: CGSize
        if hasIsland {
            let islandTop: CGFloat = topInset >= 62.0 ? 14.0 : 11.0
            // Island widths differ between models (126 pt on the 14-17 Pro, about 95 pt on the 18 Pro
            // Max); a capsule no wider than the narrowest stays hidden inside any of them.
            target = CGPoint(x: host.bounds.midX, y: islandTop + 18.5)
            restingSize = CGSize(width: 90.0, height: 36.0)
        } else {
            target = CGPoint(x: host.bounds.midX, y: topInset > 40 ? topInset * 0.54 : topInset + 24)
            restingSize = CGSize(width: 8.0, height: 8.0)
        }
        let effect = ChatBlackHoleEffect(frame: host.bounds, target: target, restingSize: restingSize)
        var capturedLayers: [CALayer] = []
        for (source, visible) in candidates {
            // A flat bitmap, not `snapshotView`: that one replicates the source's layers live, and under
            // a strong mesh warp some of them (video, masked bubble backgrounds) are drawn outside the
            // mesh as screen-wide wedges and flashes, and it follows the source as the chat clears.
            guard let image = ChatBlackHoleEffect.render(source) else { continue }
            let snapshot = UIImageView(image: image)
            let container = UIView(frame: visible)
            container.clipsToBounds = true
            effect.canvas.addSubview(container)
            container.addSubview(snapshot)

            // History is a bottom-up list. Preserve its real coordinate mapping rather than
            // assuming an upright frame; this also handles scaled previews and split-view layouts.
            let origin = source.convert(source.bounds.origin, to: host)
            let x = source.convert(CGPoint(x: source.bounds.minX + 1, y: source.bounds.minY), to: host)
            let y = source.convert(CGPoint(x: source.bounds.minX, y: source.bounds.minY + 1), to: host)
            snapshot.bounds = CGRect(origin: .zero, size: source.bounds.size)
            snapshot.layer.anchorPoint = .zero
            snapshot.transform = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y, c: y.x - origin.x, d: y.y - origin.y, tx: 0, ty: 0)
            snapshot.layer.position = CGPoint(x: origin.x - visible.minX, y: origin.y - visible.minY)
            if hideSources { capturedLayers.append(source.layer) }
        }
        guard !effect.canvas.subviews.isEmpty else { return nil }
        effect.sourceMasks = capturedLayers.map { BlackHoleSourceMask(layer: $0) }
        // The surroundings with the captured content already hidden, so that the hole bends the
        // wallpaper and the bars around it too. Taken before the effect joins the host.
        if effect.usesMesh {
            effect.installBackdrop(from: host)
        }
        host.addSubview(effect)
        effect.start()
        return effect
    }

    private static func render(_ view: UIView) -> UIImage? {
        let size = view.bounds.size
        // A full-screen list at the screen's scale; anything larger is drawn at a lower one.
        let maxPixels: CGFloat = 1400.0 * 3000.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(view.window?.screen.scale ?? 3.0, sqrt(maxPixels / max(1.0, size.width * size.height)))
        format.opaque = false
        var success = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            success = view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
        }
        return success ? image : nil
    }

    /// Stops the window's visual even when deletion was confirmed in another controller.
    public static func cancel(in host: UIView?) {
        for case let effect as ChatBlackHoleEffect in host?.subviews ?? [] {
            effect.cancel()
        }
    }

    /// Removes snapshots before a different account or the login flow takes over the windows.
    public static func cancelAll() {
        for window in UIApplication.shared.windows { self.cancel(in: window) }
    }

    private init(frame: CGRect, target: CGPoint, restingSize: CGSize) {
        self.target = target
        self.initialSize = frame.size
        let radius = min(92.0, max(60.0, frame.width * 0.205))
        self.geometry = BlackHoleGeometry(size: frame.size, center: target, radius: radius, restingSize: restingSize)
        self.accretion = BlackHoleAccretionLayer(radius: radius, center: target)
        self.particles = BlackHoleParticlesLayer(frame: CGRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        self.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.backgroundColor = .clear
        self.canvas.frame = self.bounds
        self.addSubview(self.canvas)
        self.usesMesh = self.canvas.layer.responds(to: NSSelectorFromString("setMeshTransform:"))

        // Light that bleeds over the content falling in: a white-hot rim cooling to gold. It fades to
        // transparent light, not transparent black: interpolation to .clear produces a muddy dark band
        // around a luminous halo on light chat wallpapers. The inside is transparent so the halo never
        // shows around the island-shaped hole while it opens.
        let haloRadius = radius * 2.3
        let rim = radius / haloRadius
        func stop(_ r: CGFloat) -> NSNumber { NSNumber(value: Double(rim * r)) }
        let gold = UIColor(red: 1.0, green: 0.86, blue: 0.42, alpha: 1.0)
        self.halo.type = .radial
        self.halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.halo.endPoint = CGPoint(x: 1, y: 1)
        self.halo.colors = [
            UIColor(white: 1, alpha: 0).cgColor,
            UIColor(white: 1, alpha: 0).cgColor,
            UIColor.white.cgColor,
            UIColor(red: 1.0, green: 0.99, blue: 0.9, alpha: 0.97).cgColor,
            UIColor(red: 1.0, green: 0.95, blue: 0.72, alpha: 0.78).cgColor,
            UIColor(red: 1.0, green: 0.88, blue: 0.48, alpha: 0.42).cgColor,
            gold.withAlphaComponent(0.14).cgColor,
            gold.withAlphaComponent(0.04).cgColor,
            gold.withAlphaComponent(0).cgColor
        ]
        self.halo.locations = [0, stop(0.86), stop(1.0), stop(1.1), stop(1.25), stop(1.45), stop(1.75), stop(2.05), 1.0]
        self.halo.frame = CGRect(x: target.x - haloRadius, y: target.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)
        self.layer.addSublayer(self.halo)
        self.layer.addSublayer(self.accretion)
        self.layer.addSublayer(self.particles)

        self.aperture.backgroundColor = UIColor.black.cgColor
        self.aperture.borderColor = UIColor(red: 1.0, green: 0.99, blue: 0.93, alpha: 1.0).cgColor
        self.aperture.borderWidth = 0
        self.aperture.shadowColor = UIColor(red: 1.0, green: 0.97, blue: 0.84, alpha: 1.0).cgColor
        self.aperture.shadowOpacity = 0
        self.aperture.shadowRadius = 12
        self.aperture.shadowOffset = .zero
        self.aperture.position = target
        self.aperture.bounds = CGRect(origin: .zero, size: restingSize)
        self.aperture.cornerRadius = min(restingSize.width, restingSize.height) * 0.5
        self.layer.addSublayer(self.aperture)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// A frozen copy of the host around the hole, faded into the live UI by a radial mask. The mask
    /// sits on the wrapper so that the mesh transform on the content never warps it.
    private func installBackdrop(from host: UIView) {
        let extent = self.geometry.backdropExtent
        let frame = CGRect(x: self.target.x - extent, y: self.target.y - extent, width: extent * 2.0, height: extent * 2.0)
        // Rendered after the sources were hidden, so it holds only what surrounds them.
        let format = UIGraphicsImageRendererFormat()
        format.scale = host.window?.screen.scale ?? 3.0
        format.opaque = false
        var success = false
        let image = UIGraphicsImageRenderer(size: frame.size, format: format).image { output in
            output.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
            success = host.drawHierarchy(in: host.bounds, afterScreenUpdates: true)
        }
        guard success else { return }
        let snapshot = UIImageView(image: image)
        self.backdrop.frame = frame
        self.backdrop.isUserInteractionEnabled = false
        self.backdropContent.frame = self.backdrop.bounds
        self.backdropContent.clipsToBounds = true
        snapshot.frame = self.backdrop.bounds
        self.backdropContent.addSubview(snapshot)
        self.backdrop.addSubview(self.backdropContent)
        let mask = CAGradientLayer()
        mask.type = .radial
        mask.startPoint = CGPoint(x: 0.5, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 1)
        mask.colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor(white: 1, alpha: 0).cgColor]
        mask.locations = [0, 0.72, 1]
        mask.frame = self.backdrop.bounds
        self.backdrop.layer.mask = mask
        self.backdrop.layer.opacity = 0
        self.insertSubview(self.backdrop, belowSubview: self.canvas)
        self.hasBackdrop = true
    }

    private func start() {
        let times = BlackHoleGeometry.keyframeTimes
        let geometry = self.geometry
        // Prepare a bounded set once. Core Animation interpolates it independently of the main
        // thread, instead of allocating a new mesh on every display-link callback.
        var meshes: [MeshTransform.Value] = []
        if self.usesMesh {
            // Dense enough for the lens to bend a line of text into a smooth arc around the rim.
            let columns = max(12, min(26, Int(ceil(self.bounds.width / 17))))
            let rows = max(32, min(64, Int(ceil(self.bounds.height / 16))))
            for time in times {
                guard let value = ChatBlackHoleEffect.mesh(frame: self.bounds, columns: columns, rows: rows, map: { geometry.point($0, progress: time) }) else { meshes.removeAll(); break }
                meshes.append(value)
            }
        }
        self.usesMesh = meshes.count == times.count
        var backdropMeshes: [MeshTransform.Value] = []
        if self.usesMesh && self.hasBackdrop {
            let frame = self.backdrop.frame
            for time in times {
                guard let value = ChatBlackHoleEffect.mesh(frame: frame, columns: 28, rows: 28, map: { geometry.backdropPoint($0, progress: time) }) else { backdropMeshes.removeAll(); break }
                backdropMeshes.append(value)
            }
        }
        if backdropMeshes.count != times.count {
            self.removeBackdrop()
        }
        let diameter = geometry.radius * 2.0
        let holeSizes = times.map { geometry.holeSize($0) }
        let glow = times.map { BlackHoleGeometry.glow($0) }
        let haloScale = times.enumerated().map { index, time -> NSNumber in
            let size = holeSizes[index]
            return NSNumber(value: Double(max(0.05, max(size.width, size.height) / diameter) * (1.0 + 0.14 * BlackHoleGeometry.flare(time))))
        }
        let beginTime = self.layer.convertTime(CACurrentMediaTime(), from: nil)
        func animate(_ layer: CALayer, keyPath: String, values: [Any], completion: ((Bool) -> Void)? = nil) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.keyTimes = times.map { NSNumber(value: Double($0)) }
            animation.calculationMode = .linear
            animation.duration = BlackHoleGeometry.duration
            animation.beginTime = beginTime
            animation.fillMode = .both
            if #available(iOS 15.0, *) {
                let rate = Float(self.window?.screen.maximumFramesPerSecond ?? 60)
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate)
            }
            animation.completion = completion
            layer.add(animation, forKey: "blackHole." + keyPath)
        }
        func numbers(_ values: [CGFloat]) -> [NSNumber] { values.map { NSNumber(value: Double($0)) } }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if self.usesMesh {
            self.canvas.layer.setValue(meshes.last, forKey: "meshTransform")
            animate(self.canvas.layer, keyPath: "meshTransform", values: meshes)
        } else {
            let transforms = times.map { time -> NSValue in
                let t = geometry.fallbackProgress(time)
                // Explicit matrix entries keep translation independent of the shrinking scale.
                var transform = CATransform3DMakeScale(max(0.001, 1 - t), max(0.001, 1 - t), 1)
                transform.m41 = (self.target.x - self.bounds.midX) * t
                transform.m42 = (self.target.y - self.bounds.midY) * t
                return NSValue(caTransform3D: transform)
            }
            self.canvas.layer.transform = transforms.last!.caTransform3DValue
            animate(self.canvas.layer, keyPath: "transform", values: transforms)
        }
        if self.hasBackdrop {
            self.backdropContent.layer.setValue(backdropMeshes.last, forKey: "meshTransform")
            animate(self.backdropContent.layer, keyPath: "meshTransform", values: backdropMeshes)
            animate(self.backdrop.layer, keyPath: "opacity", values: numbers(glow.map { min(1.0, $0 * 1.6) }))
        }
        self.canvas.layer.opacity = 0
        self.aperture.opacity = 0
        self.halo.opacity = 0
        self.accretion.opacity = 0
        animate(self.canvas.layer, keyPath: "opacity", values: numbers(times.map { BlackHoleGeometry.contentOpacity($0) }))

        animate(self.aperture, keyPath: "bounds", values: holeSizes.map { NSValue(cgRect: CGRect(origin: .zero, size: $0)) })
        animate(self.aperture, keyPath: "cornerRadius", values: numbers(holeSizes.map { min($0.width, $0.height) * 0.5 }))
        animate(self.aperture, keyPath: "borderWidth", values: numbers(glow.map { $0 * 1.5 }))
        animate(self.aperture, keyPath: "shadowOpacity", values: numbers(glow))
        // Fully opaque until the hole is back in the island's shape, then gone under the real island.
        animate(self.aperture, keyPath: "opacity", values: numbers(times.map { 1.0 - BlackHoleGeometry.smooth(($0 - BlackHoleGeometry.closeEnd) / 0.04) }), completion: { [weak self] _ in self?.cancel() })

        animate(self.halo, keyPath: "transform.scale", values: haloScale)
        animate(self.halo, keyPath: "opacity", values: numbers(glow))
        animate(self.accretion, keyPath: "transform.scale", values: haloScale)
        animate(self.accretion, keyPath: "opacity", values: numbers(glow.map { $0 * 0.8 }))
        // The disk spins up as matter falls in.
        animate(self.accretion, keyPath: "transform.rotation.z", values: numbers(times.map { 0.9 * $0 + 2.4 * $0 * $0 * $0 }))
        // Matter keeps streaming in for as long as the hole is fully open.
        let frameRate = Float(self.window?.screen.maximumFramesPerSecond ?? 60)
        self.particles.animate(center: self.target, radius: geometry.radius, beginTime: beginTime, duration: BlackHoleGeometry.duration, start: 0.1, end: BlackHoleGeometry.closeStart, configure: { animation in
            if #available(iOS 15.0, *) {
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: frameRate, preferred: frameRate)
            }
        })
        CATransaction.commit()
        self.observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.cancel() })
        self.observers.append(NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if UIAccessibility.isReduceMotionEnabled { self?.cancel() }
        })
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if self.bounds.size != self.initialSize { self.cancel() }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil { self.cancel() }
    }

    /// A grid over `frame` (in effect coordinates) whose vertices are moved by `map`, expressed in the
    /// unit coordinates of the layer that covers `frame`.
    private static func mesh(frame: CGRect, columns: Int, rows: Int, map: (CGPoint) -> CGPoint) -> MeshTransform.Value? {
        let mesh = MeshTransform()
        for y in 0 ... rows {
            for x in 0 ... columns {
                let source = CGPoint(x: CGFloat(x) / CGFloat(columns), y: CGFloat(y) / CGFloat(rows))
                let point = CGPoint(x: frame.minX + source.x * frame.width, y: frame.minY + source.y * frame.height)
                let warped = map(point)
                mesh.add(MeshTransform.Vertex(from: source, to: MeshTransform.Point3D(x: (warped.x - frame.minX) / frame.width, y: (warped.y - frame.minY) / frame.height, z: 0)))
            }
        }
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let topLeft = UInt32(y * (columns + 1) + x)
                mesh.add(MeshTransform.Face(indices: (topLeft, topLeft + 1, topLeft + UInt32(columns + 2), topLeft + UInt32(columns + 1)), w: (0, 0, 0, 0)))
            }
        }
        return mesh.makeValue()
    }

    /// Also used for Undo, account navigation, a second deletion, or app backgrounding.
    public func cancel() {
        guard !self.finished else { return }
        self.finished = true
        for observer in self.observers { NotificationCenter.default.removeObserver(observer) }
        self.observers.removeAll()
        self.canvas.layer.removeAllAnimations()
        self.aperture.removeAllAnimations()
        self.halo.removeAllAnimations()
        self.accretion.removeAllAnimations()
        self.accretion.contents = nil
        self.particles.removeFromSuperlayer()
        for mask in self.sourceMasks { mask.restore() }
        self.sourceMasks.removeAll()
        for snapshot in self.canvas.subviews { snapshot.removeFromSuperview() }
        if self.usesMesh { self.canvas.layer.setValue(nil, forKey: "meshTransform") }
        self.removeBackdrop()
        self.removeFromSuperview()
    }

    private func removeBackdrop() {
        guard self.hasBackdrop else { return }
        self.hasBackdrop = false
        self.backdrop.layer.removeAllAnimations()
        self.backdropContent.layer.removeAllAnimations()
        self.backdropContent.layer.setValue(nil, forKey: "meshTransform")
        self.backdrop.removeFromSuperview()
        for snapshot in self.backdropContent.subviews { snapshot.removeFromSuperview() }
    }

    deinit {
        for observer in self.observers { NotificationCenter.default.removeObserver(observer) }
        for mask in self.sourceMasks { mask.restore() }
    }
}
