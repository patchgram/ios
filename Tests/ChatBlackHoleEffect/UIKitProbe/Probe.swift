import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Black Hole Regression", sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var ran = false
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ProbeController()
        window.makeKeyAndVisible()
        self.window = window
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        guard !self.ran else { return }
        self.ran = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            (self.window?.rootViewController as? ProbeController)?.runWindowCase(rotated: false)
        }
    }
}

final class ProbeController: UIViewController {
    private let history = UIView()
    private var messages: [UILabel] = []
    private var rotated = false

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.backgroundColor = UIColor(red: 0.85, green: 0.94, blue: 0.71, alpha: 1)
        self.view.addSubview(self.history)
        for index in 0 ..< 9 {
            let label = UILabel()
            label.text = "Message \(index + 1) — black hole test"
            label.font = .systemFont(ofSize: 17)
            label.backgroundColor = index % 2 == 0 ? .white : .systemGreen
            label.layer.cornerRadius = 15
            label.clipsToBounds = true
            self.history.addSubview(label)
            self.messages.append(label)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.history.bounds = self.view.bounds
        self.history.center = CGPoint(x: self.view.bounds.midX, y: self.view.bounds.midY)
        self.history.transform = self.rotated ? CGAffineTransform(rotationAngle: .pi) : .identity
        for (index, label) in self.messages.enumerated() {
            label.transform = self.rotated ? CGAffineTransform(rotationAngle: .pi) : .identity
            let x: CGFloat = index % 2 == 0 ? 20 : 95
            let y = 140 + CGFloat(index) * 65
            label.frame = CGRect(x: self.rotated ? self.view.bounds.width - x - 280 : x,
                                 y: self.rotated ? self.view.bounds.height - y - 48 : y, width: 280, height: 48)
        }
    }

    func runWindowCase(rotated: Bool) {
        guard let window = self.view.window else { preconditionFailure("Test view must be attached") }
        precondition(!UIAccessibility.isReduceMotionEnabled, "Run the probe with system Reduce Motion disabled")
        self.rotated = rotated
        self.view.setNeedsLayout()
        self.view.layoutIfNeeded()
        // Allow the updated layout to reach the render server before snapshotting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let name = rotated ? "rotated" : "upright"
            let before = self.capture(name + "-before")
            let originalMask = self.history.layer.mask
            let effect = ChatBlackHoleEffect.play(sources: [self.history], in: window,
                clippingRect: CGRect(x: 0, y: 110, width: window.bounds.width, height: window.bounds.height - 200))
            precondition(effect != nil, "UIWindow host must start the effect even though UIWindow.window is nil")
            precondition(effect?.superview === window && self.history.layer.mask !== originalMask)
            print("PASS: \(name) UIWindow host starts; host.window is nil: \(window.window == nil)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                precondition(effect?.superview === window, "Effect must survive its initial layout")
                let image = self.capture(name + "-middle")
                let topInset = window.safeAreaInsets.top
                let center = CGPoint(x: window.bounds.midX, y: topInset > 40 ? topInset * 0.54 : topInset + 24)
                let radius = min(84.0, max(60.0, window.bounds.width * 0.20))
                let black = self.pixel(image, x: Int(center.x), y: Int(center.y + 30))
                precondition(black.0 < 20 && black.1 < 20 && black.2 < 20, "Aperture must actually render")
                let glow = self.pixel(image, x: Int(center.x + radius * 1.12), y: Int(center.y))
                precondition(glow.0 > 240 && glow.1 > 230, "Radial halo must have a non-zero vertical radius")
                let outside = self.pixel(image, x: Int(center.x + radius * 1.62), y: Int(center.y))
                let background = self.pixel(before, x: Int(center.x + radius * 1.62), y: Int(center.y))
                precondition(outside.0 >= background.0 && Int(outside.1) >= Int(background.1) - 5, "Luminous falloff must not create a dark outer ring")
                print("PASS: \(name) rendered aperture and luminous halo")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.capture(name + "-late") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                precondition(effect?.superview == nil && self.history.layer.mask === originalMask, "Completion must remove the overlay and restore source")
                self.capture(name + "-after")
                if !rotated {
                    self.runWindowCase(rotated: true)
                } else {
                    self.runViewAndCancellationCases()
                }
            }
        }
    }

    private func runViewAndCancellationCases() {
        let originalMask = self.history.layer.mask
        let effect = ChatBlackHoleEffect.play(sources: [self.history], in: self.view)
        precondition(effect != nil, "Ordinary UIView hosts must still work")
        effect?.cancel()
        precondition(effect?.superview == nil && self.history.layer.mask === originalMask)
        let detached = UIView(frame: self.view.bounds)
        precondition(ChatBlackHoleEffect.play(sources: [self.history], in: detached) == nil)
        print("PASS: UIView host, explicit cancel, detached-host rejection, natural cleanup")
        print("BLACK_HOLE_UIKIT_TESTS_PASSED")
    }

    @discardableResult private func capture(_ name: String) -> UIImage {
        let window = self.view.window!
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name + ".png")
        try! image.pngData()!.write(to: url)
        print("PROBE_IMAGE \(url.path)")
        return image
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        let pixel = image.cgImage!.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
        let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap)!
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return (bytes[0], bytes[1], bytes[2])
    }
}
