"""Compile the real confirmation helpers with a controllable presentation boundary."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift").read_text()
helpers = source[source.index("    /// Ask before any send-side mutation"):source.index("    func requestAudioRecorder(")]
stubs = r'''
import Foundation
class ViewController {}
struct TextAlertAction {
    enum Kind { case genericAction, defaultAction }
    let type: Kind
    let title: String
    let action: () -> Void
}
final class TestAlert: ViewController {
    let actions: [TextAlertAction]
    init(_ actions: [TextAlertAction]) { self.actions = actions }
}
enum Location { case root }
enum Presentation { case window(Location) }
func patchgramLocalized(_ text: String) -> String { text }
func textAlertController(context: Int, title: String?, text: String, actions: [TextAlertAction]) -> ViewController {
    return TestAlert(actions)
}
final class ChatControllerImpl {
    let context = 0
    weak var patchgramSendConfirmation: ViewController?
    var presented: [TestAlert] = []
    var paidAlertRequests = 0
    func present(_ alert: ViewController, in location: Presentation) {
        presented.append(alert as! TestAlert)
    }
    func presentPaidMessageAlertIfNeeded(completion: @escaping (Bool) -> Void) {
        paidAlertRequests += 1
        completion(false)
    }
}
extension ChatControllerImpl {
'''
tests = r'''
}
let controller = ChatControllerImpl()
var sends = 0
var draft = "recorded content"
let send: () -> Void = { sends += 1; draft = "" }
controller.patchgramConfirmMediaSending(enabled: false, text: "test", completion: send)
precondition(sends == 1 && controller.presented.isEmpty)
sends = 0
draft = "recorded content"
controller.patchgramConfirmMediaSending(enabled: true, text: "test", completion: send)
precondition(sends == 0 && draft == "recorded content")
controller.patchgramConfirmMediaSending(enabled: true, text: "test", completion: send)
precondition(controller.presented.count == 1, "Repeated taps must not stack confirmations")
controller.presented.last!.actions[0].action()
precondition(sends == 0 && draft == "recorded content", "Cancel must not run send-side mutations")
controller.patchgramConfirmMediaSending(enabled: true, text: "test", completion: send)
precondition(controller.presented.count == 2, "Cancelling must allow retry")
controller.presented.last!.actions[1].action()
precondition(sends == 1 && draft.isEmpty)
controller.presented.removeAll()
controller.patchgramConfirmMediaSending(enabled: true, text: "test", completion: send)
controller.presented.removeAll() // Outside-tap dismissal releases the presented controller.
precondition(controller.patchgramSendConfirmation == nil)
controller.patchgramConfirmMediaSending(enabled: true, text: "test", completion: send)
precondition(controller.presented.count == 1, "Outside dismissal must allow retry")
controller.presented.last!.actions[0].action()
controller.patchgramPresentMediaSendAlertIfNeeded(enabled: true, text: "test") { _ in send() }
precondition(controller.paidAlertRequests == 0)
controller.presented.last!.actions[0].action()
precondition(controller.paidAlertRequests == 0, "Cancelling must not reach the paid-send flow")
controller.patchgramPresentMediaSendAlertIfNeeded(enabled: true, text: "test") { _ in send() }
controller.presented.last!.actions[1].action()
precondition(controller.paidAlertRequests == 1 && sends == 2)
print("PASS: confirmation gate, cancel preserves content, retries, repeated taps, outside dismissal, paid-send ordering")
'''
with tempfile.TemporaryDirectory(prefix="patchgram-send-confirmation-") as directory:
    directory = Path(directory)
    main = directory / "main.swift"
    main.write_text(stubs + helpers + tests)
    executable = directory / "test"
    subprocess.run(["xcrun", "swiftc", str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
