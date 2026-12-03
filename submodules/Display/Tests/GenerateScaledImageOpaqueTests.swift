import XCTest
import UIKit
@testable import Display

/// `generateScaledImage(opaque: true)` draws into a buffer `generateImage` does not clear. An image with
/// transparency drawn there showed whatever bytes the memory held (streaks behind a Shot exported
/// without a background); the opaque path now starts from black.
final class GenerateScaledImageOpaqueTests: XCTestCase {
    private func pixels(_ image: UIImage) -> [UInt8] {
        guard let cgImage = image.cgImage else {
            return []
        }
        let width = cgImage.width
        let height = cgImage.height
        var data = [UInt8](repeating: 0xff, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }

    func testTransparentImageScaledOpaqueIsBlack() {
        // Dirty the allocator first, so an uncleared buffer is likely to hold something other than zeros.
        for _ in 0 ..< 8 {
            _ = generateImage(CGSize(width: 64.0, height: 64.0), contextGenerator: { size, context in
                context.setFillColor(UIColor.white.cgColor)
                context.fill(CGRect(origin: CGPoint(), size: size))
            }, opaque: true, scale: 1.0)
        }
        guard let transparent = generateImage(CGSize(width: 64.0, height: 64.0), contextGenerator: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
        }, opaque: false, scale: 1.0) else {
            return XCTFail("no source image")
        }
        guard let scaled = generateScaledImage(image: transparent, size: CGSize(width: 64.0, height: 64.0), opaque: true, scale: 1.0) else {
            return XCTFail("no scaled image")
        }
        let data = self.pixels(scaled)
        XCTAssertFalse(data.isEmpty)
        for i in stride(from: 0, to: data.count, by: 4) {
            XCTAssertEqual(data[i], 0, "red at pixel \(i / 4)")
            XCTAssertEqual(data[i + 1], 0, "green at pixel \(i / 4)")
            XCTAssertEqual(data[i + 2], 0, "blue at pixel \(i / 4)")
            if data[i] != 0 || data[i + 1] != 0 || data[i + 2] != 0 {
                break
            }
        }
    }

    func testHalfTransparentWhiteScaledOpaqueIsGrey() {
        guard let translucent = generateImage(CGSize(width: 8.0, height: 8.0), contextGenerator: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor(white: 1.0, alpha: 0.5).cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
        }, opaque: false, scale: 1.0) else {
            return XCTFail("no source image")
        }
        guard let scaled = generateScaledImage(image: translucent, size: CGSize(width: 8.0, height: 8.0), opaque: true, scale: 1.0) else {
            return XCTFail("no scaled image")
        }
        let data = self.pixels(scaled)
        XCTAssertFalse(data.isEmpty)
        // Half-transparent white over black: mid grey everywhere, not the memory's leftovers.
        for i in stride(from: 0, to: data.count, by: 4) {
            XCTAssertEqual(Int(data[i]), 128, accuracy: 2)
            XCTAssertEqual(Int(data[i + 1]), 128, accuracy: 2)
            XCTAssertEqual(Int(data[i + 2]), 128, accuracy: 2)
        }
    }
}
