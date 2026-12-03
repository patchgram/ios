import Foundation

struct RoundVideoStabilizationFormat {
    let index: Int
    let width: Int32
    let height: Int32
    let frameRateRanges: [ClosedRange<Double>]
    let supportsStandardStabilization: Bool
    let supportsMultiCam: Bool
}

// Prefer stabilized capture at the requested rate without paying for 4K buffers. The
// usual 1280x960 budget stays preferred; some cameras only stabilize larger formats.
func roundVideoStabilizedFormatIndex(formats: [RoundVideoStabilizationFormat], preferredWidth: Int32, preferredHeight: Int32, targetFrameRate: Double, preferredAspectRatio: Double, requiresMultiCam: Bool) -> Int? {
    guard targetFrameRate.isFinite, targetFrameRate > 0.0 else { return nil }
    let candidates = formats.filter { format in
        return format.width > 0 && format.height > 0
            && format.width <= 1920 && format.height <= 1440
            && format.supportsStandardStabilization
            && (!requiresMultiCam || format.supportsMultiCam)
            && format.frameRateRanges.contains(where: { $0.contains(targetFrameRate) })
    }
    return candidates.min(by: { lhs, rhs in
        let lhsMatchesShape = abs(Double(lhs.width) / Double(lhs.height) - preferredAspectRatio) <= 0.01
        let rhsMatchesShape = abs(Double(rhs.width) / Double(rhs.height) - preferredAspectRatio) <= 0.01
        if lhsMatchesShape != rhsMatchesShape { return lhsMatchesShape }
        let lhsFitsBudget = lhs.width <= preferredWidth && lhs.height <= preferredHeight
        let rhsFitsBudget = rhs.width <= preferredWidth && rhs.height <= preferredHeight
        if lhsFitsBudget != rhsFitsBudget { return lhsFitsBudget }
        let lhsArea = Int64(lhs.width) * Int64(lhs.height)
        let rhsArea = Int64(rhs.width) * Int64(rhs.height)
        if lhsArea != rhsArea {
            // Within the usual budget retain detail. Above it, take the smallest
            // increase that provides stabilization to limit BGRA memory/bandwidth.
            return lhsFitsBudget ? lhsArea > rhsArea : lhsArea < rhsArea
        }
        return lhs.index < rhs.index
    })?.index
}
