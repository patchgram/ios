import Foundation

func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    if !condition() { fatalError(name) }
}
func size(_ width: CGFloat, _ height: CGFloat, _ scale: CGFloat = 1) -> CGSize? {
    MTMathRenderBounds.size(width: width, ascent: height, descent: 0, scale: scale)
}
let rounded = size(20.1, 12.2, 3)
check(rounded?.width == 21 && rounded?.height == 13, "Preserve point-size rounding")
let empty = size(0, 0)
check(empty?.width == 1 && empty?.height == 1, "Preserve nonempty raster for empty geometry")
check(size(2000, 30, 3) != nil, "Allow ordinary wide scrollable formulas")
check(size(2048, 2048) != nil, "Allow exact pixel area limit")
check(size(2048.01, 2048) == nil, "Reject rounded pixel area beyond the limit")
check(size(1024, 1024, 2) != nil, "Account for Retina scale at the boundary")
check(size(1024, 1024, 3) == nil, "Reject oversized Retina allocation")
check(size(8192, 1) != nil && size(8192.01, 1) == nil, "Bound a single image dimension")
for value: CGFloat in [.nan, .infinity, -.infinity, -1] {
    check(size(value, 20) == nil, "Reject invalid width")
    check(size(20, value) == nil, "Reject invalid height")
    check(size(20, 20, value) == nil, "Reject invalid scale")
}
check(size(20, 20, 0) == nil, "Reject zero scale")
check(size(.greatestFiniteMagnitude, 20, 3) == nil, "Reject multiplication overflow")
check(size(10000, 20, 0.01) == nil, "Do not allow enormous point geometry at a tiny scale")
check(MTMathRenderBounds.size(width: 20, ascent: .greatestFiniteMagnitude, descent: .greatestFiniteMagnitude, scale: 1) == nil, "Reject height overflow")
check(MTMathRenderBounds.size(width: 20, ascent: 10, descent: .nan, scale: 1) == nil, "Reject NaN descent")
print("PASS: formula raster bounds, rounding, Retina scale, invalid and overflowing geometry")
