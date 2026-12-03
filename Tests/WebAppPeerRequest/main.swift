import Foundation

var checks = 0
var failures = 0
func expect(_ value: Bool, _ label: String) {
    checks += 1
    if !value { failures += 1; print("FAIL: \(label)") }
}
func checkEvent(_ event: WebAppPeerRequest.Event?, _ name: String, _ requestId: String) {
    expect(event?.name == name, "event name \(name)")
    let data = event?.data.data(using: .utf8)
    let payload = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
    expect(payload?["req_id"] == requestId, "event carries original request ID")
}
let loading = WebAppPeerRequest(requestId: "fetch")
expect(loading.finish(succeeded: true) == nil, "fetch completion alone is not success")
checkEvent(loading.finish(succeeded: false), "requested_chat_failed", "fetch")
expect(loading.finish(succeeded: false) == nil, "one result per request")

let invalid = WebAppPeerRequest(requestId: "invalid")
expect(!invalid.beginSelection(maxQuantity: 0), "reject nonpositive limit")
expect(!invalid.beginSelection(maxQuantity: -1), "reject negative limit")
expect(!invalid.beginSending(peerCount: 1), "cannot send before selection")
checkEvent(invalid.finish(succeeded: false), "requested_chat_failed", "invalid")

let multiple = WebAppPeerRequest(requestId: "multi")
expect(multiple.beginSelection(maxQuantity: 10), "prepare ten-user picker")
expect(multiple.selectionLimit == 10, "retain bot selection limit")
expect(!multiple.beginSelection(maxQuantity: 100), "cannot overwrite active selection")
expect(multiple.finish(succeeded: true) == nil, "selection is not server confirmation")
expect(!multiple.beginSending(peerCount: 0), "empty selection must not be sent")
expect(!multiple.beginSending(peerCount: 11), "over-limit selection must not be sent")
expect(multiple.selectionPresenceChanged(isPresent: false) == nil, "pending presentation is not cancellation")
expect(multiple.selectionPresenceChanged(isPresent: true) == nil, "picker enters navigation")
expect(multiple.selectionPresenceChanged(isPresent: true) == nil, "pushing another screen keeps selection alive")
expect(multiple.beginSending(peerCount: 10), "valid maximum selection enters sending")
expect(!multiple.beginSending(peerCount: 1), "double submit is ignored")
expect(multiple.selectionPresenceChanged(isPresent: false) == nil, "closing submitted picker is not cancellation")
checkEvent(multiple.finish(succeeded: true), "requested_chat_sent", "multi")
expect(multiple.finish(succeeded: false) == nil, "late failure cannot overwrite success")

let cancelled = WebAppPeerRequest(requestId: "cancel")
expect(cancelled.beginSelection(maxQuantity: 1), "single-user picker")
expect(cancelled.selectionPresenceChanged(isPresent: true) == nil, "single picker appears")
checkEvent(cancelled.selectionPresenceChanged(isPresent: false), "requested_chat_failed", "cancel")
expect(!cancelled.beginSending(peerCount: 1), "late selection after cancellation is ignored")
expect(cancelled.selectionPresenceChanged(isPresent: false) == nil, "cancellation is not emitted twice")

let error = WebAppPeerRequest(requestId: "quote\"\n🌴")
expect(error.beginSelection(maxQuantity: 1), "prepare error case")
expect(!error.beginSending(peerCount: 2), "single-user limit")
expect(error.beginSending(peerCount: 1), "submit one user")
checkEvent(error.finish(succeeded: false), "requested_chat_failed", "quote\"\n🌴")
expect(error.finish(succeeded: true) == nil, "late completion after error is ignored")
if failures > 0 { print("\(failures) failures / \(checks) checks"); exit(1) }
print("PASS: \(checks) selection limits, cancellation, submission and correlated events")
