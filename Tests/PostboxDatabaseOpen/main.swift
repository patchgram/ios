import Darwin
import Foundation
import SwiftSignalKit

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func descriptorCount() -> Int {
    return (0 ..< 4096).filter { fcntl(Int32($0), F_GETFD) != -1 }.count
}

func readOnce<T>(_ signal: Signal<T, NoError>) -> T {
    let done = DispatchSemaphore(value: 0)
    var result: T?
    let disposable = signal.start(next: { value in
        result = value
        done.signal()
    })
    check(done.wait(timeout: .now() + 10) == .success, "storage operation must complete")
    disposable.dispose()
    return result!
}

let root = NSTemporaryDirectory() + "postbox-open-" + UUID().uuidString
if CommandLine.arguments[1] != "interrupt" {
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
}
defer { try? FileManager.default.removeItem(atPath: root) }

switch CommandLine.arguments[1] {
case "encryption", "interrupt":
    let child = CommandLine.arguments[1] == "interrupt"
    let fixtureRoot = child ? CommandLine.arguments[2] : root
    let queue = Queue(name: "account-encryption-test")
    queue.sync {
        let path = fixtureRoot + "/db_sqlite"
        func parameters(_ seed: UInt8) -> ValueBoxEncryptionParameters {
            return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: seed, count: 32))!, salt: .init(data: Data(repeating: seed, count: 16))!).requiringEncryption()
        }
        let target = parameters(1)
        let otherDevice = parameters(2)
        func open(_ parameters: ValueBoxEncryptionParameters?, owner: Bool = true) -> SqliteValueBox? {
            return SqliteValueBox(basePath: fixtureRoot, queue: queue, isTemporary: !owner, isReadOnly: !owner, useCaches: false, removeDatabaseOnError: owner, encryptionParameters: parameters, upgradeProgress: { _ in })
        }
        let table = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: 42)
        let marker = Data("synthetic account record".utf8)
        func writeFixture(_ box: SqliteValueBox) {
            box.begin()
            box.set(table, key: key, value: MemoryBuffer(data: marker))
            box.fullTextSet(ValueBoxFullTextTable(id: 2000), collectionId: "c", itemId: "item", contents: "synthetic search", tags: "")
            box.commit()
            box.internalClose()
        }
        func verifyEncrypted() {
            check(SqliteValueBox.probeDatabaseKeyState(basePath: root, encryptionParameters: target) == .current, "database requires its device key")
            check(SqliteValueBox.probeDatabaseKeyState(basePath: root, encryptionParameters: otherDevice) == .unreadable, "foreign key rejected")
            check(open(otherDevice) == nil, "wrong key cannot reset the database")
            for owner in [true, false] {
                guard let box = open(target, owner: owner) else { fatalError("encrypted reopen") }
                box.begin()
                guard let value = box.get(table, key: key) else { fatalError("record lost") }
                check(Data(bytes: value.memory, count: value.length) == marker, "record unchanged")
                box.commit()
                box.internalClose()
            }
        }
        if child {
            SqliteValueBox.setReencryptionStepObserver(databasePath: path, { step in
                if step.rawValue == CommandLine.arguments[3] {
                    _exit(77)
                }
                return true
            })
            _ = open(target)
            fatalError("interruption point not reached")
        }
        let lockPath = SqliteValueBoxOwnerLock.lockPath(databasePath: path)
        try! FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        check(open(target) == nil, "owner lock is mandatory for account storage")
        try! FileManager.default.removeItem(atPath: lockPath)
        writeFixture(open(target)!)
        verifyEncrypted()
        SqliteValueBox.removeDatabaseFiles(databasePath: path)
        writeFixture(open(nil)!)
        check(open(target, owner: false) == nil, "extensions reject legacy plaintext")
        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: path, { 0 })
        check(open(target) == nil, "no plaintext fallback on low disk")
        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: path, nil)
        for stop in [SqliteValueBoxReencryptionStep.exclusive, .exported, .verified, .sourceSidecarsRemoved] {
            var interrupted = false
            SqliteValueBox.setReencryptionStepObserver(databasePath: path, { step in
                if step == stop {
                    interrupted = true
                    return false
                }
                return true
            })
            check(open(target) == nil && interrupted, "failed migration must block opening at \(stop)")
            check(SqliteValueBox.probeDatabaseKeyState(basePath: root, encryptionParameters: target) == .plaintext, "source retained until replacement")
        }
        SqliteValueBox.setReencryptionStepObserver(databasePath: path, nil)
        // Terminate without running Swift cleanup on both sides of the atomic rename.
        for stop in [SqliteValueBoxReencryptionStep.verified, .renamed] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["interrupt", root, stop.rawValue]
            try! process.run()
            process.waitUntilExit()
            check(process.terminationStatus == 77, "simulated process termination")
            let state = SqliteValueBox.probeDatabaseKeyState(basePath: root, encryptionParameters: target)
            check(state == (stop == .verified ? .plaintext : .current), "atomic replacement after crash")
        }
        guard let migrated = open(target) else { fatalError("retry failed: \(takeLogs().suffix(20))") }
        migrated.internalClose()
        verifyEncrypted()
    }
case "diagnostics":
    // Real CANTOPEN failures must preserve numeric OS/SQLite diagnostics without
    // logging database paths or account identifiers at this boundary.
    check(Database(root + "/missing/private-account/database", readOnly: false) == nil, "missing parent must fail")
    let missingLogs = takeLogs()
    check(missingLogs.count == 1, "one diagnostic per failed SQLite open")
    let missing = missingLogs.joined()
    check(missing.contains("result=14"), "diagnostic identifies SQLITE_CANTOPEN")
    check(missing.contains("extended="), "extended SQLite error is recorded")
    check(missing.contains("systemErrno=2"), "missing directory retains SQLite ENOENT")
    check(missing.contains("guardErrno=2"), "guard failure retains its own ENOENT")
    check(missing.contains("readOnly=false"), "open mode is recorded")
    check(!missing.contains(root) && !missing.contains("private-account"), "diagnostic redacts path")
    check(Database(root + "/missing-readonly", readOnly: true) == nil, "read-only open cannot create database")
    let readOnly = takeLogs().joined()
    check(readOnly.contains("readOnly=true"), "read-only failure distinguishable")
    check(readOnly.contains("guardErrno=0"), "successful guard open does not report stale errno")
    do { check(Database(":memory:", readOnly: false) != nil, "memory database opens") }
    check(takeLogs().isEmpty, "successful opens do not add diagnostic noise")
case "descriptors":
    // Warm up SQLite so lazy initialization doesn't affect the count.
    do { check(Database(root + "/warmup", readOnly: false) != nil, "warmup") }
    let before = descriptorCount()
    for _ in 0 ..< 32 {
        autoreleasepool {
            let database = Database(root + "/repeat", readOnly: false)
            check(database != nil, "repeated open")
        }
    }
    check(descriptorCount() == before, "database opens must not leak guard file descriptors")
    try FileManager.default.createDirectory(atPath: root + "/blocked", withIntermediateDirectories: true)
    for _ in 0 ..< 32 {
        check(Database(root + "/blocked", readOnly: false) == nil, "directory cannot be opened as a database")
    }
    check(descriptorCount() == before, "failed opens must close their guard descriptors too")
case "unavailable":
    // A directory in place of the database deterministically produces CANTOPEN.
    // Existing sentinel data must survive every extension open attempt.
    try FileManager.default.createDirectory(atPath: root + "/db_sqlite", withIntermediateDirectories: true)
    let sentinel = Data("preserve existing data".utf8)
    try sentinel.write(to: URL(fileURLWithPath: root + "/db_sqlite/sentinel"))
    let queue = Queue(name: "database-open-test")
    queue.sync {
        for _ in 0 ..< 3 {
            let database = SqliteValueBox(basePath: root, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })
            check(database == nil, "extension open should return nil without trapping")
        }
    }
    let preserved = try Data(contentsOf: URL(fileURLWithPath: root + "/db_sqlite/sentinel"))
    check(preserved == sentinel, "existing data preserved")
    let neighbors = try FileManager.default.contentsOfDirectory(atPath: (root as NSString).deletingLastPathComponent)
    check(neighbors.filter { $0.hasPrefix((root as NSString).lastPathComponent + "_test") }.isEmpty, "extension must not create diagnostic databases")
case "persistent":
    let id = Data("persisted-resource".utf8)
    do {
        let storage = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root, isMainProcess: true)
        storage.add(reference: StorageBox.Reference(peerId: 1, messageNamespace: 0, messageId: 2), to: id, contentType: 1)
        storage.update(id: id, size: 456)
        check(readOnce(storage.get(ids: [id])).count == 1, "main process writes index")
    }
    let reopened = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root, isMainProcess: false)
    check(readOnce(reopened.get(ids: [id])).count == 1, "healthy extension reads persistent index")
    check(readOnce(reopened.totalSize()) == 456, "persistent sizes survive reopen")
case "storage":
    try FileManager.default.createDirectory(atPath: root + "/db/db_sqlite", withIntermediateDirectories: true)
    let sentinel = Data("keep cache index".utf8)
    try sentinel.write(to: URL(fileURLWithPath: root + "/db/db_sqlite/sentinel"))
    let storage = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root, isMainProcess: false)
    let id = Data("test-resource".utf8)
    storage.add(reference: StorageBox.Reference(peerId: 1, messageNamespace: 0, messageId: 2), to: id, contentType: 1)
    storage.update(id: id, size: 123)
    let entries = readOnce(storage.get(ids: [id]))
    check(entries.count == 1 && entries[0].id == id, "temporary index remains usable")
    check(readOnce(storage.getAllStats()).total.contentTypes[1]?.size == 123, "temporary index statistics")
    check(readOnce(storage.enumerateItems(startingWith: nil, limit: 10)).ids == [id], "temporary index enumeration")
    let removed = DispatchSemaphore(value: 0)
    storage.remove(peerIds: [PeerId(1)], includeIds: [], excludeIds: [], completion: { ids in
        check(ids == [id], "remove callback returns the temporary resource")
        removed.signal()
    })
    check(removed.wait(timeout: .now() + 10) == .success, "remove callback completes")
    check(readOnce(storage.get(ids: [id])).isEmpty, "temporary resource removed")
    let preserved = try Data(contentsOf: URL(fileURLWithPath: root + "/db/db_sqlite/sentinel"))
    check(preserved == sentinel, "fallback must preserve persistent storage")
default:
    fatalError("unknown test")
}
print("PASS: \(CommandLine.arguments[1])")
