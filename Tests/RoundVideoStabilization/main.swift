import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
func format(_ id: Int, _ width: Int32, _ height: Int32, stable: Bool = true, range: ClosedRange<Double> = 1 ... 60, multiCam: Bool = true) -> RoundVideoStabilizationFormat {
    return RoundVideoStabilizationFormat(index: id, width: width, height: height, frameRateRanges: [range], supportsStandardStabilization: stable, supportsMultiCam: multiCam)
}
func pick(_ formats: [RoundVideoStabilizationFormat], rate: Double = 60, multiCam: Bool = false) -> Int? {
    return roundVideoStabilizedFormatIndex(formats: formats, preferredWidth: 1280, preferredHeight: 960, targetFrameRate: rate, preferredAspectRatio: 4.0 / 3.0, requiresMultiCam: multiCam)
}
expect(pick([format(0, 1280, 960, stable: false), format(1, 1280, 960)]) == 1, "Stable format must beat an otherwise identical unstable format")
expect(pick([format(0, 1280, 960, stable: false), format(1, 1920, 1440)]) == 1, "Bounded larger stable capture must survive the old VGA/960p cap")
expect(pick([format(0, 1280, 960), format(1, 1920, 1440)]) == 0, "Do not enlarge capture when stabilization already fits the preferred budget")
expect(pick([format(0, 1280, 720), format(1, 1920, 1440)]) == 1, "Keep 4:3 framing when a stable format supports it")
expect(pick([format(0, 1280, 960, stable: false), format(1, 1920, 1080)]) == 1, "Use a bounded alternate shape when it is the only stabilized option")
expect(pick([format(0, 1280, 960, stable: false), format(1, 1920, 1440, range: 1 ... 30)]) == nil, "Force 60 must not silently become 30 for stabilization")
expect(pick([format(0, 1920, 1440, range: 1 ... 120)]) == 0, "A 120-capable range containing 60 is valid")
expect(pick([format(0, 1920, 1440, range: 120 ... 240)]) == nil, "A high-speed-only format cannot capture 60")
expect(pick([format(0, 1920, 1440, range: 1 ... 30)], rate: 30) == 0, "Low-power 30 fps still gets stabilization")
expect(pick([format(0, 3840, 2160), format(1, 4032, 3024)]) == nil, "Do not allocate 4K buffers to stabilize a round video")
expect(pick([format(0, 1280, 960, multiCam: false)], multiCam: true) == nil, "MultiCam sessions must only receive supported formats")
expect(pick([format(0, 0, 0), format(1, 1280, 960)]) == 1, "Ignore malformed dimensions")
expect(pick([]) == nil, "No suitable format keeps the existing capture fallback")
print("Round-video stabilization selection: FPS, framing, buffer budget and MultiCam checks passed")
