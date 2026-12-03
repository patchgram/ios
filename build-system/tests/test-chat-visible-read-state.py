#!/usr/bin/env python3
"""Execute the real visible-read subscriber and receipt policy without an iOS build."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
history = (ROOT / 'submodules/TelegramUI/Sources/ChatHistoryListNode.swift').read_text()
management = history.split('private func beginReadHistoryManagement() {', 1)[1]
subscriber = management.split('startStrict(next: { [weak self] ', 1)[1].split('}).strict())', 1)[0]
parameters, body = subscriber.split(' in\n', 1)
has_sender_hold = 'holdsReadsForSender' in parameters
# Support the old subscriber signature so the regression runs against the original bug too.
closure_type = '(MessageIndex, Bool, Bool) -> Void' if has_sender_hold else '(MessageIndex, Bool) -> Void'
call = 'consume(index, canRead, suspicious)' if has_sender_hold else 'consume(index, canRead)'
sync = (ROOT / 'submodules/TelegramCore/Sources/State/SynchronizePeerReadState.swift').read_text()
receipt_policy = sync.split('let patchgramSuppressReads = ', 1)[1].split('\n', 1)[0]
fixture = r'''
import Foundation
struct MessageId { typealias Namespace = Int; var namespace: Int }
struct MessageIndex: Comparable {
    var id: MessageId; var value: Int
    static func == (l: Self, r: Self) -> Bool { l.id.namespace == r.id.namespace && l.value == r.value }
    static func < (l: Self, r: Self) -> Bool { l.value < r.value }
}
final class Atomic<T> {
    var value: T
    init(value: T) { self.value = value }
    func modify(_ f: (T) -> T) -> T { value = f(value); return value }
}
enum Location { case peer, replyThread, customChatContents }
final class Settings { var skipReadHistory = false }
final class Shared { let immediateExperimentalUISettings = Settings() }
final class Account { var isSupportUser = false }
final class Context {
    let sharedContext = Shared(); let account = Account(); var applied: [MessageIndex] = []
    func applyMaxReadIndex(for: Location, contextHolder: Int, messageIndex: MessageIndex) { applied.append(messageIndex) }
}
final class History {
    let context = Context(); var chatLocation = Location.peer; let chatLocationContextHolder = 0
    func subscriber() -> (MessageIndex, Bool, Bool) -> Void {
        let previousMaxIncomingMessageIndexByNamespace = Atomic<[MessageId.Namespace: MessageIndex]>(value: [:])
        let consume: CLOSURE_TYPE = { [weak self] PARAMETERS in
BODY
        }
        return { index, canRead, suspicious in CALL }
    }
}
var checks = 0
func check(_ value: Bool, _ name: String) {
    guard value else { fputs("FAIL: \(name)\n", stderr); exit(1) }
    checks += 1
}
func index(_ value: Int, _ namespace: Int = 0) -> MessageIndex { MessageIndex(id: MessageId(namespace: namespace), value: value) }
let h = History(); let read = h.subscriber()
// A visible incoming 'hi' from a user still showing Block/Add Contact must clear our badge.
read(index(1), true, true)
check(h.context.applied == [index(1)], "opening a visible message from a non-contact clears its local unread badge")
read(index(1), true, true); read(index(0), true, false)
check(h.context.applied.count == 1, "same and older read indices are deduplicated")
read(index(2), false, true)
check(h.context.applied.count == 1, "background/browser/preview canRead=false does not consume history")
read(index(2), true, true)
check(h.context.applied.last == index(2), "foreground eligibility consumes the pending visible message")
read(index(1, 1), true, false)
check(h.context.applied.last == index(1, 1), "read progress is independent per namespace")
let skipped = History(); skipped.context.sharedContext.immediateExperimentalUISettings.skipReadHistory = true
skipped.subscriber()(index(1), true, true)
check(skipped.context.applied.isEmpty, "skip-read setting is retained")
let support = History(); support.context.account.isSupportUser = true
support.subscriber()(index(1), true, true)
check(support.context.applied.isEmpty, "support account gate is retained")
let custom = History(); custom.chatLocation = .customChatContents
custom.subscriber()(index(1), true, true)
check(custom.context.applied.isEmpty, "custom contents do not read account history")
let thread = History(); thread.chatLocation = .replyThread
thread.subscriber()(index(1), true, true)
check(thread.context.applied.count == 1, "reply-thread read still forwards")
struct PeerId { func toInt64() -> Int64 { 42 } }
enum PatchgramRuntime {
    static var disableReadMessages = false
    static var readMessagesOnAction = false
    static var allowed = false
    static func isReadOnActionAllowed(_ id: Int64) -> Bool { allowed }
}
func suppress(_ exception: Bool = false) -> Bool {
    let peerId = PeerId(); let patchgramIsReadException = exception
    return RECEIPT_POLICY
}
check(!suppress(), "normal opening sends normal receipts")
PatchgramRuntime.disableReadMessages = true
check(suppress(), "explicit disable-read setting suppresses receipts independently of local reads")
PatchgramRuntime.readMessagesOnAction = true
check(suppress(), "opening alone does not authorize read-on-action receipts")
PatchgramRuntime.allowed = true
check(!suppress(), "a deliberate authorized action releases read receipts")
PatchgramRuntime.allowed = false
check(!suppress(true), "explicit peer exceptions retain normal receipt behavior")
print("Visible chat read state and receipt privacy: \(checks) checks passed")
'''
for token, value in [('CLOSURE_TYPE', closure_type), ('PARAMETERS', parameters), ('BODY', body), ('CALL', call), ('RECEIPT_POLICY', receipt_policy)]:
    fixture = fixture.replace(token, value)
with tempfile.TemporaryDirectory(prefix='patchgram-visible-read-') as directory:
    main = Path(directory) / 'main.swift'
    main.write_text(fixture)
    executable = Path(directory) / 'check'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', str(main), '-o', str(executable)], check=True, cwd=ROOT)
    subprocess.run([str(executable)], check=True, cwd=ROOT)
