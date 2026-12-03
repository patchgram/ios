import Foundation
import CoreGraphics

let UIScreenPixel: CGFloat = 1.0 / 3.0
func floorToScreenPixels(_ value: CGFloat) -> CGFloat { floor(value * 3.0) / 3.0 }
struct Component { let maxHeight: CGFloat? }
struct Layout { let field: CGRect; let background: CGRect; let height: CGFloat }

func layout(legacy isLegacyDesign: Bool, maximum: CGFloat?, availableHeight: CGFloat = 1000.0, textHeight: CGFloat) -> Layout {
    let component = Component(maxHeight: maximum)
    let availableSize = CGSize(width: 234.0, height: availableHeight)
    // PRODUCTION_SETUP
    let fieldAvailableSize = CGSize(width: isLegacyDesign ? (availableSize.width - legacyTextInset * 2.0 + backgroundPaddingValue * 2.0) : (availableSize.width + horizontalInset * 2.0), height: textFieldAvailableHeight)
    // PRODUCTION_MEASUREMENT
    // PRODUCTION_SIZE
    // PRODUCTION_FRAME
    return Layout(field: textFieldFrame, background: CGRect(x: -backgroundPaddingValue, y: topInset, width: size.width + backgroundPaddingValue * 2.0, height: size.height), height: size.height + topInset)
}

var failures = 0
var checks = 0
func expect(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: \(message)") }
}
// A comment large enough to exceed the compact legacy field must stay inside it.
let long = layout(legacy: true, maximum: 280.0, textHeight: 240.0)
expect(long.field.minY >= long.background.minY, "long legacy comment overlaps the alert title")
expect(long.field.maxY <= long.background.maxY, "long legacy comment overlaps the public-comment row")
expect(long.field.height < 240.0, "long comment needs a bounded scrolling viewport")
for maximum: CGFloat? in [nil, 0.0, 12.0, 32.0, 61.0, 150.0, 280.0] {
    for measured: CGFloat in [24.0, 50.0, 80.0, 140.0, 280.0, 5000.0] {
        let result = layout(legacy: true, maximum: maximum, textHeight: measured)
        expect(result.field.minY >= result.background.minY - 0.001, "legacy top containment: \(String(describing: maximum)), \(measured)")
        expect(result.field.maxY <= result.background.maxY + 0.001, "legacy bottom containment: \(String(describing: maximum)), \(measured)")
        expect(result.field.height >= 0.0, "negative viewport")
        if let maximum { expect(result.height <= maximum + 0.001, "component maximum exceeded") }
    }
}
// Existing short legacy and glass layouts retain their dimensions and text origin.
let short = layout(legacy: true, maximum: nil, textHeight: 24.0)
expect(short.field.height == 24.0 && short.background.height == 34.0, "short legacy field changed")
expect(short.field.minX == 2.0 && short.field.minY == 13.0, "legacy insets changed")
let glass = layout(legacy: false, maximum: 280.0, textHeight: 240.0)
expect(glass.field.height == 240.0 && glass.background.height > 260.0, "glass field unexpectedly capped")
expect(glass.field.minY >= glass.background.minY && glass.field.maxY <= glass.background.maxY, "glass containment")
expect(glass.field.minX == -4.0, "glass text origin changed")
if failures > 0 { print("\(failures) failures / \(checks) checks"); exit(1) }
print("PASS: \(checks) alert field containment, scrolling viewport and legacy/glass controls")
