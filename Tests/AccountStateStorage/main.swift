import Foundation

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if !condition {
        print("FAIL: \(message)")
        failures += 1
    }
}
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let path = directory.appendingPathComponent("atomic-state").path
let key = AccountManagerAtomicStateKey(deviceKey: Data(repeating: 1, count: 32), deviceSalt: Data(repeating: 2, count: 16))
let wrongKey = AccountManagerAtomicStateKey(deviceKey: Data(repeating: 3, count: 32), deviceSalt: Data(repeating: 4, count: 16))
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--writer" {
    let sharedPath = CommandLine.arguments[2]
    let fileLock = try AccountManagerAtomicStateLock(basePath: URL(fileURLWithPath: sharedPath).deletingLastPathComponent().path)
    for _ in 0 ..< 40 {
        try fileLock.lock()
        let data = try loadAtomicStateData(atomicStatePath: sharedPath, atomicStateKey: key)
        let value = try JSONDecoder().decode(Int.self, from: data)
        Thread.sleep(forTimeInterval: 0.001)
        try storeAtomicStateData(JSONEncoder().encode(value + 1), atomicStatePath: sharedPath, atomicStateKey: key)
        fileLock.unlock()
    }
    exit(0)
}
let older = Data("{\"records\":[]}".utf8)
let current = Data("{\"records\":[{\"id\":\"123\"}]}".utf8)
let sealed = AccountManagerAtomicStateProtection.seal(current, key: key.symmetricKey)!
try older.write(to: URL(fileURLWithPath: path))
try sealed.write(to: URL(fileURLWithPath: path + ".enc"))
check(try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key) == current, "valid sealed state is loaded")
for (testKey, name) in [(Optional(wrongKey), "wrong key"), (nil, "missing key")] {
    do {
        _ = try loadAtomicStateData(atomicStatePath: path, atomicStateKey: testKey)
        check(false, "\(name) must not silently roll back to plaintext")
    } catch {}
    check(try Data(contentsOf: URL(fileURLWithPath: path + ".enc")) == sealed, "failed load preserves sealed bytes")
}
try Data("damaged".utf8).write(to: URL(fileURLWithPath: path + ".enc"))
do {
    _ = try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key)
    check(false, "damaged ciphertext must not silently roll back to plaintext")
} catch {}
try FileManager.default.removeItem(atPath: path + ".enc")
check(try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key) == older, "legacy plaintext remains readable when no sealed state exists")

// Migration commits only encrypted data and removes the legacy copy after readback.
try storeAtomicStateData(current, atomicStatePath: path, atomicStateKey: key)
check(!FileManager.default.fileExists(atPath: path), "migration removes plaintext")
check(try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key) == current, "migration survives reopen")
try storeAtomicStateData(older, atomicStatePath: path, atomicStateKey: key)
check(try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key) == older, "a committed account removal survives reopen")
let committed = try Data(contentsOf: URL(fileURLWithPath: path + ".enc"))
do {
    try storeAtomicStateData(current, atomicStatePath: path, atomicStateKey: nil)
    check(false, "missing key must not write plaintext")
} catch {}
check(try Data(contentsOf: URL(fileURLWithPath: path + ".enc")) == committed, "missing write key preserves committed state")
check(!FileManager.default.fileExists(atPath: path), "failed write creates no plaintext")
// A directory at the destination forces a real filesystem write failure, without relying on
// permissions (the runner may be privileged).
let blocked = directory.appendingPathComponent("blocked").path
try FileManager.default.createDirectory(atPath: blocked + ".enc", withIntermediateDirectories: true)
do {
    try storeAtomicStateData(current, atomicStatePath: blocked, atomicStateKey: key)
    check(false, "encrypted write failure must be reported")
} catch {}
check(!FileManager.default.fileExists(atPath: blocked), "failed encrypted write must not fall back to plaintext")
do {
    _ = try loadAtomicStateData(atomicStatePath: blocked, atomicStateKey: key)
    check(false, "unreadable encrypted path must not count as missing")
} catch AccountManagerAtomicStateStorageError.missing {
    check(false, "read failure incorrectly classified as a fresh install")
} catch {}
let fresh = directory.appendingPathComponent("fresh").path
do {
    _ = try loadAtomicStateData(atomicStatePath: fresh, atomicStateKey: key)
    check(false, "fresh installation has no state")
} catch AccountManagerAtomicStateStorageError.missing {} catch {
    check(false, "missing files should permit first-run initialization")
}
try FileManager.default.createDirectory(at: directory.appendingPathComponent("account-123"), withIntermediateDirectories: true)
check(try atomicStateHasAccountDirectories(basePath: directory.appendingPathComponent("accounts-metadata").path), "orphaned account databases are detected")

// Real separate processes sharing the production lock and encrypted file.
let sharedPath = directory.appendingPathComponent("concurrent-state").path
try storeAtomicStateData(Data("0".utf8), atomicStatePath: sharedPath, atomicStateKey: key)
var processes: [Process] = []
for _ in 0 ..< 4 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--writer", sharedPath]
    try process.run()
    processes.append(process)
}
for process in processes {
    process.waitUntilExit()
    check(process.terminationStatus == 0, "concurrent writer completed")
}
check(try loadAtomicStateData(atomicStatePath: sharedPath, atomicStateKey: key) == Data("160".utf8), "concurrent writers must not lose committed updates")
if failures != 0 { exit(1) }
print("Account state read, migration, write-failure and four-process concurrency checks passed")
