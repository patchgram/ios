#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
path = root/'submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletStickerWaveView.swift'
source = path.read_text()
start = source.index('func walletStickerRenderSize(')
end = source.index('\nprivate final class WalletStickerWaveLayer', start)
helper = source[start:end]
cases = r'''
for scale: CGFloat in [1, 2, 3] {
 for side: CGFloat in [0.01, 1, 64, 256, 512, 2048, 10000, 1000000, 1e100, 1e308] {
  let bounds = CGSize(width: side, height: side * 0.5)
  let size = walletStickerRenderSize(bounds: bounds, scale: scale)!
  precondition(size.width >= 1 && size.width <= 2048 && size.height >= 1 && size.height <= 2048)
  precondition(size.width.isFinite && size.height.isFinite)
  if side * scale <= 2048 {
   precondition(size.width == max(1, ceil(side * scale)))
   precondition(size.height == max(1, ceil(side * 0.5 * scale)))
  } else {
   precondition(abs(size.width / size.height - 2) < 0.01)
  }
  // Exercise double-buffering with a conservative four-pixel padding budget.
  let atlasWidth = ((Int(size.width + 4) * 2 + 63) / 64) * 64
  precondition(atlasWidth <= 4160)
 }
}
for invalid: CGFloat in [0, -1, .infinity, -.infinity, .nan] {
 precondition(walletStickerRenderSize(bounds: CGSize(width: invalid, height: 100), scale: 3) == nil)
 precondition(walletStickerRenderSize(bounds: CGSize(width: 100, height: invalid), scale: 3) == nil)
 precondition(walletStickerRenderSize(bounds: CGSize(width: 100, height: 100), scale: invalid) == nil)
}
print("PASS: native raster sizes retained, huge logical sizes use bounded textures, atlas budget bounded, invalid sizes skipped")
'''
cases += r"""
guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal device unavailable") }
for side: CGFloat in [64, 10000, 1e100] {
 autoreleasepool {
  let size = walletStickerRenderSize(bounds: CGSize(width: side, height: side), scale: 3)!
  let width = max(1024, ((Int(size.width + 4) * 2 + 63) / 64) * 64)
  let height = max(512, ((Int(size.height + 4) + 63) / 64) * 64)
  let properties: [String: Any] = [
   kIOSurfaceWidth as String: width, kIOSurfaceHeight as String: height,
   kIOSurfaceBytesPerElement as String: 4, kIOSurfacePixelFormat as String: kCVPixelFormatType_32BGRA
  ]
  let surface = IOSurfaceCreate(properties as CFDictionary)!
  let descriptor = MTLTextureDescriptor()
  descriptor.pixelFormat = .bgra8Unorm
  descriptor.width = width; descriptor.height = height
  descriptor.storageMode = .shared; descriptor.usage = .renderTarget
  precondition(device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0) != nil)
 }
}
print("PASS: actual Metal/IOSurface allocation succeeds for normal and oversized logical sticker bounds")
"""
with tempfile.TemporaryDirectory(prefix='wallet-sticker-render-') as directory:
 file=Path(directory)/'main.swift'; binary=Path(directory)/'tests'
 file.write_text('import Foundation\nimport CoreGraphics\nimport Metal\nimport IOSurface\nimport CoreVideo\n'+helper+cases)
 subprocess.run(['swiftc',str(file),'-o',str(binary)],check=True)
 subprocess.run([str(binary)],check=True)
assert 'width: Int(renderSize.width)' in source and 'height: Int(renderSize.height)' in source
assert 'let side = Float(min(self.bounds.width, 2048.0) / 1.6)' in source
assert 'self.bounds.width * scale' not in source
subprocess.run(['swiftc','-frontend','-parse',str(path)],check=True)
