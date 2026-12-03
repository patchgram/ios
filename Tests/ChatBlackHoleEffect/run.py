from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / 'submodules/TelegramUI/Components/ChatBlackHoleEffect/Sources/BlackHoleGeometry.swift'
checks = r'''
import Foundation
import CoreGraphics
for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393), CGSize(width: 1024, height: 1366)] {
    let target = CGPoint(x: size.width / 2, y: 32)
    for y in stride(from: CGFloat(0), through: size.height, by: 25) {
        for x in stride(from: CGFloat(0), through: size.width, by: 25) {
            let p = CGPoint(x: x, y: y)
            precondition(BlackHoleGeometry.point(p, size: size, target: target, progress: 0) == p)
            precondition(BlackHoleGeometry.point(p, size: size, target: target, progress: 1) == target)
            for progress in stride(from: CGFloat(0), through: 1, by: 0.02) {
                let result = BlackHoleGeometry.point(p, size: size, target: target, progress: progress)
                precondition(result.x.isFinite && result.y.isFinite)
            }
        }
    }
    let left = BlackHoleGeometry.point(CGPoint(x: 10, y: 150), size: size, target: target, progress: 0.4)
    let right = BlackHoleGeometry.point(CGPoint(x: size.width - 10, y: 150), size: size, target: target, progress: 0.4)
    precondition(left.x < right.x && right.x - left.x < size.width * 0.6, "the approaching content narrows without inverting")
}
// Boundary jumps were hidden by the black disk on some layouts, but broke interpolation.
let size = CGSize(width: 1024, height: 1366)
let target = CGPoint(x: 512, y: 32)
for p in [CGPoint(x: 0, y: 0), CGPoint(x: 1024, y: 1366)] {
    for boundary: CGFloat in [0.12, 0.86] {
        let before = BlackHoleGeometry.point(p, size: size, target: target, progress: boundary - 0.000001)
        let after = BlackHoleGeometry.point(p, size: size, target: target, progress: boundary + 0.000001)
        precondition(hypot(after.x - before.x, after.y - before.y) < 0.01, "motion jumps at a phase boundary")
    }
}
precondition(BlackHoleGeometry.aperture(0) == 0 && BlackHoleGeometry.aperture(1) == 0)
precondition(BlackHoleGeometry.aperture(0.5) == 1)
let times = BlackHoleGeometry.keyframeTimes
precondition(times.first == 0 && times.last == 1 && times.count <= 104)
var worstError: CGFloat = 0
var worstSample = ""
for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393), CGSize(width: 1024, height: 1366)] {
    let target = CGPoint(x: size.width / 2, y: 32)
    for index in 0 ..< times.count - 1 {
        precondition(times[index] < times[index + 1])
        for y in stride(from: CGFloat(0), through: size.height, by: 35) {
            for x in stride(from: CGFloat(0), through: size.width, by: 65) {
                let p = CGPoint(x: x, y: y)
                let a = BlackHoleGeometry.point(p, size: size, target: target, progress: times[index])
                let b = BlackHoleGeometry.point(p, size: size, target: target, progress: times[index + 1])
                let exact = BlackHoleGeometry.point(p, size: size, target: target, progress: (times[index] + times[index + 1]) / 2)
                if hypot(exact.x - target.x, exact.y - target.y) > 43 {
                    let error = hypot(exact.x - (a.x + b.x) / 2, exact.y - (a.y + b.y) / 2)
                    if error > worstError { worstError = error; worstSample = "size=\(size) point=\(p) time=\(times[index])" }
                }
            }
        }
    }
}
FileHandle.standardError.write(Data("interpolation: \(worstError) pt; \(worstSample)\n".utf8))
precondition(worstError < 2, "sampled animation deviates visibly from the continuous curve")
print("PASS: continuous phase boundaries and bounded interpolation error: \(worstError) pt")

import QuartzCore
let layer = CALayer()
layer.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
layer.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
let originalMask = CALayer()
originalMask.frame = layer.bounds
originalMask.backgroundColor = CGColor(gray: 1, alpha: 1)
layer.mask = originalMask
func alphaSum(_ layer: CALayer) -> Int {
    let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    layer.render(in: context)
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    return stride(from: 3, to: 8 * 8 * 4, by: 4).reduce(0) { $0 + Int(bytes[$1]) }
}
precondition(alphaSum(layer) > 0)
let concealment = BlackHoleSourceMask(layer: layer)
// Chat layout writes alpha=1 and native removal adds an opacity animation. Neither may reveal it.
layer.opacity = 1
let fade = CABasicAnimation(keyPath: "opacity")
fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.2
layer.add(fade, forKey: "nativeRemoval")
precondition(alphaSum(layer) == 0, "layout or removal opacity must not reveal the captured source")
concealment.restore()
precondition(layer.mask === originalMask && alphaSum(layer) > 0)
concealment.restore()
precondition(layer.mask === originalMask, "restoration is idempotent")
let replaced = BlackHoleSourceMask(layer: layer)
let newerMask = CALayer()
layer.mask = newerMask
replaced.restore()
precondition(layer.mask === newerMask, "cleanup cannot overwrite a newer source mask")
print("PASS: native layer visibility under opacity changes, original-mask restoration, newer-mask ownership")
print("PASS: portrait/landscape/tablet geometry, identity, consumption, narrowing, finite vertices, aperture lifecycle")
'''
with tempfile.TemporaryDirectory(prefix='bg-black-hole-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(checks)
    subprocess.run(['xcrun', 'swiftc', str(source), str(source.with_name('BlackHoleSourceMask.swift')), str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
