import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ProbeController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class ProbeController: UIViewController {
    let card = UIView(frame: CGRect(x: 30, y: 180, width: 350, height: 220))
    let glass = WalletGiftChipGlassView(frame: .zero)
    let model = UIView(frame: CGRect(x: 0, y: 0, width: 350, height: 220))
    let chip = CGRect(x: 250, y: 28, width: 64, height: 64)
    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = .white
        self.card.backgroundColor = UIColor(red: 0.85, green: 0.38, blue: 0.63, alpha: 1)
        self.card.layer.cornerRadius = 20
        self.card.layer.zPosition = 127.98
        self.glass.layer.zPosition = 127.99
        self.model.layer.zPosition = 128.0
        self.view.addSubview(self.card)
        self.view.addSubview(self.glass)
        self.model.frame.origin = self.card.frame.origin
        let gift = UILabel(frame: self.chip.insetBy(dx: 18, dy: 18))
        gift.text = "★"
        gift.textColor = .white
        gift.textAlignment = .center
        self.model.addSubview(gift)
        self.view.addSubview(self.model)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.run(step: 0) }
    }
    func run(step: Int) {
        let states: [(String, CGFloat, CGFloat, CGFloat, Bool)] = [
            ("flat", 0, 0, 1, false),
            ("tiny_positive", 0.01, 0.01, 1, false),
            ("tiny_negative", -0.01, -0.01, 1, false),
            ("tiny_mixed", -0.01, 0.01, 1, false),
            ("lifted", 0.4, 0.22, 1, false),
            ("opposite", -0.4, -0.22, 1, false),
            ("mixed", -0.4, 0.22, 1, false),
            ("collapsed", 0.4, 0.22, 0.7, false),
            ("recolored", 0.4, 0.22, 1, true)
        ]
        let names = states.map { $0.0 }
        guard step < names.count else {
            self.glass.removeFromSuperview()
            precondition(self.glass.superview == nil)
            let result = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("result.txt")
            try! "PASS: nine actual-depth native material states and cleanup".write(to: result, atomically: true, encoding: .utf8)
            print("WALLET_GIFT_GLASS_UIKIT_PASSED")
            return
        }
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 650.0
        let state = states[step]
        print("GIFT_GLASS_CHECK \(state.0)")
        transform = CATransform3DRotate(transform, state.1, 1, 0, 0)
        transform = CATransform3DRotate(transform, state.2, 0, 1, 0)
        transform = CATransform3DScale(transform, state.3, state.3, 1)
        let surfaceTransform = ProcessInfo.processInfo.arguments.contains("-originalDepth") ? transform : walletGiftGlassOrderedProjection(transform)
        self.card.layer.transform = surfaceTransform
        self.model.layer.transform = surfaceTransform
        if state.4 { self.card.backgroundColor = UIColor(red: 0.2, green: 0.68, blue: 0.86, alpha: 1) }
        self.glass.update(frame: self.chip, cornerRadius: 14, project: { self.card.convert($0, to: self.view) })
        precondition(CATransform3DIsIdentity(self.glass.layer.transform))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: self.view.bounds.size, format: format).image { _ in self.view.drawHierarchy(in: self.view.bounds, afterScreenUpdates: false) }
            func pixel(_ point: CGPoint) -> (CGFloat, CGFloat, CGFloat) {
                let cg = image.cgImage!.cropping(to: CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1))!
                let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
                context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let data = context.data!.assumingMemoryBound(to: UInt8.self)
                return (CGFloat(data[0]) / 255, CGFloat(data[1]) / 255, CGFloat(data[2]) / 255)
            }
            let bounds = self.glass.frame
            let inside = pixel(CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.2))
            let corner = pixel(CGPoint(x: bounds.minX + 1, y: bounds.minY + 1))
            precondition(inside.0 + inside.1 + inside.2 > 1, "Glass must not turn black after projection")
            precondition(max(inside.0, inside.1, inside.2) - min(inside.0, inside.1, inside.2) > 0.1, "Backdrop must retain the colored card")
            precondition(inside.0 + inside.1 + inside.2 > corner.0 + corner.1 + corner.2 + 0.1, "Rounded corner must remain clear of material")
            if state.4 { precondition(inside.2 > inside.0, "Live backdrop must follow new card color") }
            precondition((self.glass.subviews.first as? UIVisualEffectView)?.layer.cornerRadius ?? 0 > 5)
            let data = image.pngData()!
            let path = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(names[step] + ".png")
            try! data.write(to: path)
            print("GIFT_GLASS_IMAGE \(path.path)")
            if state.0 == "lifted" && ProcessInfo.processInfo.arguments.contains("-holdLifted") { return }
            self.run(step: step + 1)
        }
    }
}
