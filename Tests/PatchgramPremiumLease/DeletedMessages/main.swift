import Foundation
import CryptoKit
import SwiftSignalKit
import Postbox
func expect(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) } }
func message(_ id: Int32, namespace: Int32 = 0, saved: Bool) -> Message {
    Message(id: MessageId(peerId: PeerId(1), namespace: namespace, id: id), text: "saved text \(id)", attributes: saved ? [PatchgramDeletedMessageAttribute(timestamp: 123)] : [], media: [Media("resource-\(id)")])
}
PatchgramRuntime.saveDeletedMessages = true
PatchgramRuntime.clearPremiumAccess(leasePending: true)
expect(!PatchgramRuntime.saveDeletedMessages, "missing/expired lease disallows new retention")
let saved = message(1, saved: true)
let unsaved = message(2, saved: false)
let scheduled = message(3, namespace: 3, saved: true)
let quickReply = message(4, namespace: 5, saved: true)
let unsavedSecret = message(5, namespace: 2, saved: false)
let unsavedEphemeral = message(6, namespace: 7, saved: false)
let transaction = Transaction([saved, unsaved, scheduled, quickReply, unsavedSecret, unsavedEphemeral])
let remaining = patchgramMarkMessagesDeleted(transaction: transaction, ids: [saved.id, saved.id, unsaved.id, scheduled.id, quickReply.id, unsavedSecret.id, unsavedEphemeral.id])
expect(!remaining.contains(saved.id), "duplicate notification deletion after expiry preserves saved message")
expect(Set(remaining) == Set([unsaved.id, scheduled.id, quickReply.id, unsavedSecret.id, unsavedEphemeral.id]), "unsaved and excluded namespaces still delete without premium")
transaction.deleteMessages(remaining)
expect(transaction.getMessage(saved.id) === saved, "saved message identity and text remain intact")
expect((transaction.getMessage(saved.id)?.attributes.first as? PatchgramDeletedMessageAttribute)?.timestamp == 123, "original tombstone unchanged")
expect(transaction.getMessage(saved.id)?.media.first === saved.media.first, "retained media reference unchanged")
expect(!transaction.removedResources.contains("resource-1"), "previously saved media is not sent to deletion")
expect(transaction.removedResources.contains("resource-2"), "unsaved deletion still removes its media")
expect(transaction.updateCount == 0, "duplicate tombstones do not append attributes or mutate saved content")
print("Actual deletion helper preserves existing history after expiry and rejects new retention")

let globalSaved = message(10, saved: true)
let globalUnsaved = message(11, saved: false)
let globalTransaction = Transaction([globalSaved, globalUnsaved])
let globalRemaining = patchgramMarkMessagesDeletedWithGlobalIds(transaction: globalTransaction, ids: [10, 10, 11, 404])
expect(globalRemaining == [11, 404], "global deletion preserves saved duplicates and retains unresolved deletion events")
globalTransaction.deleteMessagesWithGlobalIds(globalRemaining)
expect(globalTransaction.getMessage(globalSaved.id) === globalSaved, "global deletion preserves saved attributes and message")
expect(!globalTransaction.removedResources.contains("resource-10"), "global saved media excluded from resource cleanup")
expect(globalTransaction.removedResources == ["resource-11"], "only unsaved global message resources removed")

// Bootstrap an authentic test-root lease through the actual production store/runtime, then
// move its injected continuous clock to the exact deadline without using calendar time.
let signingRoot = Curve25519.Signing.PrivateKey()
let boot = PatchgramPremiumLeaseClock.bootIdentity!
let anchor = PatchgramPremiumLeaseClock.now + 10
let currentTime = Atomic<Double>(value: anchor + 1)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("patchgram-deletion-" + UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let store = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: Data(repeating: 7, count: 32), appGroupIdentifier: "pgtests", rootPublicKey: signingRoot.publicKey.rawRepresentation)
let claims: [String: Any] = ["iss": "patchgram", "sub": "42", "deviceSessionId": "session", "iat": 1000, "exp": 1120]
let encoded = try! JSONSerialization.data(withJSONObject: claims).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
let payload = String(data: try! JSONSerialization.data(withJSONObject: ["premium": ["active": true], "token": "e30.\(encoded).sig"]), encoding: .utf8)!
let path = PatchgramConst.Premium.sessionPathPrefix + "session/refresh"
let canonical = ["PATCHGRAM_PREMIUM_RESPONSE_V1", "POST", path, "retention", payload].joined(separator: "\n")
let response = try! JSONSerialization.data(withJSONObject: ["requestId": "retention", "payload": payload, "signature": signingRoot.signature(for: Data(canonical.utf8)).base64EncodedString()])
let lease = PatchgramPremiumLease.verified(responseData: response, requestId: "retention", method: "POST", path: path, sessionId: "session", requestStartedAt: anchor, now: anchor + 1, bootIdentity: boot, rootPublicKey: signingRoot.publicKey.rawRepresentation)!
expect(store.beginSession(now: anchor - 5, bootIdentity: boot), "retention test session starts")
defer { store.endSession() }
expect(store.save(lease, now: anchor + 1, bootIdentity: boot), "verified retention lease stored")
PatchgramRuntime.configurePremiumLeaseStore(store: store, allowCachedLease: true, clock: { currentTime.with { $0 } }, authenticationKey: Data(repeating: 7, count: 32))
// The real deletion helpers distinguish the conversation peer from the message author.
let bot = TelegramUser()
bot.botInfo = true
let botMessage = message(30, saved: false)
let botTransaction = Transaction([botMessage])
botTransaction.peers[botMessage.id.peerId] = bot
expect(!PatchgramRuntime.saveDeletedFromBots, "bot retention defaults off")
expect(patchgramMarkMessagesDeleted(transaction: botTransaction, ids: [botMessage.id]) == [botMessage.id], "bot private chats are deleted by default")
expect(patchgramMarkMessagesDeletedWithGlobalIds(transaction: botTransaction, ids: [30]) == [30], "global-id bot deletions follow the same setting")
expect(botTransaction.updateCount == 0, "disabled bot retention never stamps a deleted attribute")
PatchgramRuntime.saveDeletedFromBots = true
expect(patchgramMarkMessagesDeletedWithGlobalIds(transaction: botTransaction, ids: [30]).isEmpty, "opt-in retains bot deletions")
expect(botTransaction.updateCount == 1, "bot opt-in writes a tombstone")
PatchgramRuntime.saveDeletedFromBots = false
expect(patchgramMarkMessagesDeleted(transaction: botTransaction, ids: [botMessage.id]).isEmpty, "turning off the setting preserves previously saved history")
let groupMessage = message(31, saved: false)
let groupTransaction = Transaction([groupMessage])
groupTransaction.peers[groupMessage.id.peerId] = TelegramGroup()
expect(patchgramShouldSaveDeletedMessage(transaction: groupTransaction, id: groupMessage.id), "groups remain eligible when bot retention is off")
let humanMessage = message(32, saved: false)
let humanTransaction = Transaction([humanMessage])
humanTransaction.peers[humanMessage.id.peerId] = TelegramUser()
expect(patchgramShouldSaveDeletedMessage(transaction: humanTransaction, id: humanMessage.id), "ordinary private chats remain eligible")
let mixedBotMessage = message(33, saved: false)
let mixedHumanMessage = Message(id: MessageId(peerId: PeerId(9), namespace: 0, id: 34), text: "human", attributes: [], media: [])
let mixedTransaction = Transaction([mixedBotMessage, mixedHumanMessage])
mixedTransaction.peers[mixedBotMessage.id.peerId] = bot
mixedTransaction.peers[mixedHumanMessage.id.peerId] = TelegramUser()
expect(patchgramMarkMessagesDeletedWithGlobalIds(transaction: mixedTransaction, ids: [33, 34, 33]) == [33, 33], "mixed global batch deletes bots and retains human chats independently")
expect(mixedTransaction.getMessage(mixedHumanMessage.id)?.attributes.first is PatchgramDeletedMessageAttribute, "human message in mixed batch is saved")
print("Bot-private-chat opt-in retention tests passed")

let initiallyUnsaved = message(20, saved: false)
let laterUnsaved = message(21, saved: false)
let expiryTransaction = Transaction([initiallyUnsaved, laterUnsaved])
expect(patchgramMarkMessagesDeletedWithGlobalIds(transaction: expiryTransaction, ids: [20, 404]).isEmpty, "active global retention preserves existing unresolved-id behavior")
expect(expiryTransaction.getMessage(initiallyUnsaved.id)?.attributes.first is PatchgramDeletedMessageAttribute, "active lease permits new tombstone")
let _ = currentTime.swap(anchor + 120)
expect(!PatchgramRuntime.saveDeletedMessages, "strict gate closes at exact 120-second boundary")
expect(patchgramMarkMessagesDeleted(transaction: expiryTransaction, ids: [initiallyUnsaved.id, laterUnsaved.id]) == [laterUnsaved.id], "duplicate notification at expiry preserves only previously retained history")
expect(patchgramMarkMessagesDeletedWithGlobalIds(transaction: expiryTransaction, ids: [20, 21, 404]) == [21, 404], "global duplicate at expiry preserves only previously retained history")
let _ = patchgramMarkMessagesDeleted(transaction: expiryTransaction, ids: [initiallyUnsaved.id])
expect(expiryTransaction.updateCount == 1, "only first authenticated deletion writes a tombstone")
// Explicit deletion still goes straight to Postbox and can remove retained history.
expiryTransaction.deleteMessages([initiallyUnsaved.id])
expect(expiryTransaction.getMessage(initiallyUnsaved.id) == nil, "explicit user deletion remains possible")
print("Actual global/notification retention tests passed for absent and expired leases")
