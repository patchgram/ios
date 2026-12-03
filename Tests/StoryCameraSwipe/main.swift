import Foundation

struct Directions: OptionSet {
    let rawValue: Int
    static let rightEdge = Directions(rawValue: 1)
    static let rightCenter = Directions(rawValue: 2)
    static let left = Directions(rawValue: 4)
    static let right: Directions = [.rightEdge, .rightCenter]
}
struct Recognizer { let currentAllowedDirections: Directions }
enum WidthClass { case compact, regular }
struct Metrics { var widthClass: WidthClass }
struct Layout { var metrics: Metrics }
struct Filter { let id: Int }
struct Controller { var isStoryPostingAvailable: Bool }
struct CallManager { var hasActiveCall: Bool }
struct SharedContext { var callManager: CallManager? }
struct Context { var sharedContext: SharedContext }
enum PatchgramRuntime { static var disableSwipeToRecordStory = false }

final class Harness {
    var availableFilters = [Filter(id: 0), Filter(id: 1)]
    var selectedId = 0
    var validLayout: (Layout, Int)? = (Layout(metrics: Metrics(widthClass: .compact)), 0)
    var controller: Controller? = Controller(isStoryPostingAvailable: true)
    var context = Context(sharedContext: SharedContext(callManager: CallManager(hasActiveCall: false)))
    func gestureAllowed() -> Bool { return /* GESTURE_AVAILABILITY */ }
    func cameraAllowed(_ recognizer: Recognizer) -> Bool {
        // CAMERA_PREDICATE
        return canOpenStoryCamera
    }
}
var checks = 0
var failures = 0
func expect(_ value: Bool, _ expected: Bool, _ message: String) {
    checks += 1
    if value != expected { failures += 1; print("FAIL: \(message)") }
}
let h = Harness()
let right = Recognizer(currentAllowedDirections: .rightCenter)
for disabled in [false, true] {
    PatchgramRuntime.disableSwipeToRecordStory = disabled
    for count in [1, 2] {
        h.availableFilters = (0..<count).map { Filter(id: $0) }
        expect(h.gestureAllowed(), count > 1 || !disabled, "folder gesture remains available: disabled=\(disabled), folders=\(count)")
        expect(h.cameraAllowed(right), !disabled, "camera start honors setting: disabled=\(disabled), folders=\(count)")
        expect(h.cameraAllowed(Recognizer(currentAllowedDirections: .rightEdge)), !disabled, "edge camera start honors setting")
    }
}
PatchgramRuntime.disableSwipeToRecordStory = false
h.availableFilters = [Filter(id: 0), Filter(id: 1)]
expect(h.cameraAllowed(Recognizer(currentAllowedDirections: .left)), false, "leftward folder swipe does not open camera")
h.selectedId = 1
expect(h.cameraAllowed(right), false, "later folder does not open camera")
h.selectedId = 0
h.context.sharedContext.callManager = CallManager(hasActiveCall: true)
expect(h.cameraAllowed(right), false, "active call blocks camera")
h.context.sharedContext.callManager = nil
expect(h.cameraAllowed(right), true, "absent call manager preserves normal swipe")
h.controller?.isStoryPostingAvailable = false
expect(h.cameraAllowed(right), false, "posting unavailable blocks camera")
h.controller = nil
expect(h.cameraAllowed(right), false, "missing controller blocks camera")
h.controller = Controller(isStoryPostingAvailable: true)
h.validLayout?.0.metrics.widthClass = .regular
expect(h.cameraAllowed(right), false, "regular width keeps camera swipe disabled")
h.validLayout = nil
expect(h.cameraAllowed(right), false, "missing layout blocks camera")
if failures > 0 { print("\(failures) failures / \(checks) checks"); exit(1) }
print("PASS: \(checks) story-camera swipe setting, folder navigation and availability checks")
