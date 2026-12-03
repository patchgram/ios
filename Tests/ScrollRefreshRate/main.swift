import Foundation
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    precondition(condition(), name)
    checks += 1
}
let driver = SharedDisplayLinkDriver.shared
let animation = driver.add(framesPerSecond: .max) { _ in }
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "ordinary animations stay adaptive")
let scrolling = driver.add(framesPerSecond: .max, requiresMaximumFrameRate: true) { _ in }
check(CADisplayLink.latest.preferredFrameRateRange == CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120), "drag requests full ProMotion rate")
let second = driver.add(framesPerSecond: .max, requiresMaximumFrameRate: true) { _ in }
scrolling.isPaused = true
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "another scrolling list retains high rate")
second.isPaused = true
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "paused requests do not keep high rate")
scrolling.isPaused = false
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "resuming restores high rate")
scrolling.invalidate()
CADisplayLink.latest.tick()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "scroll end restores adaptive animation rate")
second.isPaused = false
let oldLink = CADisplayLink.latest!
driver.updateForegroundState(false)
check(oldLink.invalidated, "background stops display link")
UIScreen.main.maximumFramesPerSecond = 60
driver.updateForegroundState(true)
check(CADisplayLink.latest.preferredFrameRateRange == .default, "60 Hz screen keeps system timing")
UIScreen.main.maximumFramesPerSecond = 120
second.isPaused = true
second.isPaused = false
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "120 Hz hint restored on capable screen")
second.invalidate()
animation.invalidate()
let finalLink = CADisplayLink.latest!
finalLink.tick()
check(finalLink.invalidated, "no frame callbacks when idle")
print("PASS: \(checks) refresh-rate lifecycle checks")

// Exercise the actual CoreList adapter tracking property, not just ListView or the driver.
let ordinary = driver.add(framesPerSecond: .max) { _ in }
let chat = CoreListTrackingFixture()
chat.beginDragging()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "CoreList finger-down drag requests ProMotion")
chat.endDragging()
CADisplayLink.latest.tick()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "CoreList release removes the drag-only request")
// CoreList starts its own high-rate flight before reporting didEndDragging.
chat.beginDragging()
let flight = driver.add(framesPerSecond: .max, requiresMaximumFrameRate: true) { _ in }
chat.endDragging()
CADisplayLink.latest.tick()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "finger release does not downgrade a live flight")
flight.invalidate()
CADisplayLink.latest.tick()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "flight completion permits adaptive timing")
chat.beginDragging()
chat.leaveHierarchy()
CADisplayLink.latest.tick()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 30, "leaving chat mid-drag releases high refresh")
chat.beginDragging()
check(CADisplayLink.latest.preferredFrameRateRange.minimum == 120, "a later gesture can acquire high refresh again")
chat.endDragging()
ordinary.invalidate()
CADisplayLink.latest.tick()
print("PASS: \(checks) total checks including CoreList dragging")
