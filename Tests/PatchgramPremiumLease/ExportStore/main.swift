import Foundation
func expect(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) } }
let testRoot = FileManager.default.temporaryDirectory.appendingPathComponent("patchgram-export-cancellation-" + UUID().uuidString)
try! FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: testRoot) }
func source(_ name: String) -> URL {
    let directory = testRoot.appendingPathComponent(name)
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try! Data("Existing retained export data".utf8).write(to: directory.appendingPathComponent("index.html"))
    return directory
}
let store = PatchgramExportedChatsStore.shared
let retained = store.add(accountId: 0, peerId: 0, title: "Lease cancellation test", userIdString: nil, date: 1, messageCount: 1, contentDirectory: source("retained"))!
defer { store.remove(id: retained.id) }
let beforeIds = Set(store.list().map { $0.id })
let immediatelyCancelledSource = source("immediate")
expect(store.add(accountId: 0, peerId: 0, title: "Cancelled", userIdString: nil, date: 2, messageCount: 1, contentDirectory: immediatelyCancelledSource, isCancelled: { true }) == nil, "expired queued export cannot start")
expect(FileManager.default.fileExists(atPath: immediatelyCancelledSource.path), "pre-start cancellation preserves source")
var accessChecks = 0
let interrupted = store.add(accountId: 0, peerId: 0, title: "Interrupted", userIdString: nil, date: 3, messageCount: 1, contentDirectory: source("interrupted"), isCancelled: {
    accessChecks += 1
    return accessChecks >= 2
})
expect(interrupted == nil, "lease expiration during archive prevents commit")
expect(Set(store.list().map { $0.id }) == beforeIds, "cancellation preserves every previously completed export")
expect(FileManager.default.fileExists(atPath: retained.contentDirectory.appendingPathComponent("index.html").path), "prior export bytes preserved")
print("Production export-store pre-start and in-progress cancellation tests passed")
