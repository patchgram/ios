#!/usr/bin/env python3
"""Exercise production zoom forwarding with a capture-device test double.

The test double models a ramp between calls; a physical camera is still required
for AVFoundation interpolation, lens transitions, recording and audio validation.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source=(root / 'submodules/Camera/CameraLegacy/Sources/CameraDevice.swift').read_text()
methods=source[source.index('    func setZoomLevel('):source.index('    /// What the currently selected device')]
harness='''import Foundation
final class AVCaptureDevice {
 var videoZoomFactor: CGFloat = 2
 var minAvailableVideoZoomFactor: CGFloat = 1
 var neutralZoomFactor: CGFloat = 2
 var isRampingVideoZoom = false
 var target: CGFloat = 2
 var rate: Float = 0
 func cancelVideoZoomRamp() { isRampingVideoZoom = false }
 func ramp(toVideoZoomFactor target: CGFloat, withRate rate: Float) { self.target = target; self.rate = rate; isRampingVideoZoom = true }
 func advance(_ duration: CGFloat) { if isRampingVideoZoom { let delta = target - videoZoomFactor; videoZoomFactor += min(abs(delta), CGFloat(rate) * duration) * (delta < 0 ? -1 : 1); if videoZoomFactor == target { isRampingVideoZoom = false } } }
}
final class CameraDevice {
 var videoDevice: AVCaptureDevice? = AVCaptureDevice()
 func transaction(_ device: AVCaptureDevice, update: (AVCaptureDevice) -> Void) { update(device) }
 func clampedZoomFactor(_ value: CGFloat, for device: AVCaptureDevice) -> CGFloat { min(10, max(1, value)) }
'''+methods+'''}
let camera = CameraDevice()
let device = camera.videoDevice!
camera.rampZoom(10, rate: 4)
assert(device.videoZoomFactor == 2 && device.isRampingVideoZoom)
device.advance(0.25)
assert(device.videoZoomFactor == 3)
camera.rampZoom(1, rate: 4)
assert(device.videoZoomFactor == 3 && device.target == 1)
device.advance(0.25)
assert(device.videoZoomFactor == 2)
camera.setZoomLevel(0)
assert(!device.isRampingVideoZoom && device.videoZoomFactor == 2)
camera.rampZoom(10, rate: 4)
camera.setZoomDelta(0.5)
assert(!device.isRampingVideoZoom && device.videoZoomFactor == 1)
camera.rampZoom(100, rate: 4)
assert(device.target == 10)
camera.resetZoom()
assert(!device.isRampingVideoZoom && device.videoZoomFactor == 2)
camera.rampZoom(1, rate: 4)
device.advance(1)
assert(device.videoZoomFactor == 1 && !device.isRampingVideoZoom)
print("native zoom forwarding: interpolation, replacement, same-factor/manual cancellation, pinch, clamp, reset passed")
'''
with tempfile.TemporaryDirectory(prefix='round-video-zoom-') as directory:
    p = Path(directory) / 'native.swift'
    p.write_text(harness)
    subprocess.run(['swift', str(p)], check=True)
