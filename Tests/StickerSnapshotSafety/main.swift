import UIKit

// Invalid sizes are returned only by this test getter. They are never assigned
// to UIView/CALayer geometry, which could crash before the method under test.
final class SnapshotView: UIView {
    var sampledBounds: CGRect?

    override var bounds: CGRect {
        get { return self.sampledBounds ?? super.bounds }
        set { super.bounds = newValue }
    }
}

final class Node {
    let view = SnapshotView()
    var frame: CGRect { return self.view.frame }
}

final class Source {
    let contentNode = Node()
}

final class SnapshotSubject {
    let imageNode = Node()
    let contextSourceNode = Source()

// PRODUCTION_SNAPSHOT_METHOD
}

let test = CommandLine.arguments[1]
let size: CGSize
switch test {
case "zeroWidth": size = CGSize(width: 0, height: 125)
case "zeroHeight": size = CGSize(width: 125, height: 0)
case "empty": size = .zero
case "negativeWidth": size = CGSize(width: -1, height: 125)
case "negativeHeight": size = CGSize(width: 125, height: -1)
case "nanWidth": size = CGSize(width: CGFloat.nan, height: 125)
case "nanHeight": size = CGSize(width: 125, height: CGFloat.nan)
case "infiniteWidth": size = CGSize(width: CGFloat.infinity, height: 125)
case "infiniteHeight": size = CGSize(width: 125, height: CGFloat.infinity)
case "valid": size = CGSize(width: 64, height: 125)
default: fatalError("Unknown test: \(test)")
}

let subject = SnapshotSubject()
let syntheticBounds = !size.width.isFinite || !size.height.isFinite || size.width < 0 || size.height < 0
subject.imageNode.view.frame = CGRect(origin: CGPoint(x: 19, y: 23), size: syntheticBounds ? CGSize(width: 64, height: 125) : size)
subject.contextSourceNode.contentNode.view.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
let colorView = UIView(frame: subject.imageNode.frame)
colorView.backgroundColor = .red
subject.contextSourceNode.contentNode.view.addSubview(colorView)
if syntheticBounds {
    subject.imageNode.view.sampledBounds = CGRect(origin: .zero, size: size)
}

let snapshot = subject.makeContentSnapshot()
if test == "valid" {
    guard let (image, frame) = snapshot else { fatalError("Valid snapshot unexpectedly nil") }
    precondition(frame == CGRect(x: 19, y: 23, width: 64, height: 125), "Snapshot frame changed")
    precondition(image.size == CGSize(width: 64, height: 125), "Snapshot size changed")
    var pixel: [UInt8] = [0, 0, 0, 0]
    pixel.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    precondition(pixel == [255, 0, 0, 255], "Snapshot crop/color changed: \(pixel)")
} else {
    precondition(snapshot == nil, "Invalid snapshot must be nil")
}
precondition(UIGraphicsGetCurrentContext() == nil, "Graphics context leaked")
print("PASS \(test)")
