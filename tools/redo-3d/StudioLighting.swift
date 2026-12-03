// Legacy build40 environment generator; current assets use ExtractBlendLighting.py.
// Offline neutral studio softboxes for the model's reflection environment.
import AppKit
import Foundation
let width = 512
let height = 256
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
for y in 0 ..< height {
    for x in 0 ..< width {
        let u = Double(x) / Double(width)
        let v = Double(y) / Double(height)
        func box(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double) -> Double {
            let dx = min(abs(u - cx), 1 - abs(u - cx)) / w
            let dy = abs(v - cy) / h
            return exp(-pow(dx, 8) - pow(dy, 8))
        }
        let light = 0.18 + 0.82 * box(0.2, 0.35, 0.09, 0.2) + 0.7 * box(0.7, 0.43, 0.09, 0.2) + 0.15 * pow(1 - v, 2)
        let value = Int(min(255, max(0, light * 255)))
        var pixel = [value, value, value, 255]
        pixel.withUnsafeMutableBufferPointer { bitmap.setPixel($0.baseAddress!, atX: x, y: y) }
    }
}
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
