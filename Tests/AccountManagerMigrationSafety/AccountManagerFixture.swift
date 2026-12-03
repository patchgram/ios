
import Foundation
struct Types {}
enum Challenge: String, Codable { case none, passcode }
struct AccountManagerAtomicState<T>: Codable {
    var accessChallengeData: Challenge
}
struct LegacyRecords { var records: [Int] = []; func getRecords() -> [Int] { records } }
struct LegacyMetadata {
    var challenge: Challenge = .none
    var current: Int? = nil
    var auth: Int? = nil
    func getAccessChallengeData() -> Challenge { challenge }
    func getCurrentAccountId() -> Int? { current }
    func getCurrentAuthAccount() -> Int? { auth }
}
struct AccessChallenge { var prepare: (Bool) throws -> Void }
func postboxLog(_ value: String) {}
func postboxLogSync() {}
final class Manager {
    let atomicStatePath: String
    let atomicStateKey: AccountManagerAtomicStateKey?
    let legacyRecordTable: LegacyRecords
    let legacyMetadataTable: LegacyMetadata
    var currentAtomicState = AccountManagerAtomicState<Types>(accessChallengeData: .none)
    init?(basePath: String, key: AccountManagerAtomicStateKey?, records: LegacyRecords = LegacyRecords(), metadata: LegacyMetadata = LegacyMetadata(), prepare: @escaping (Bool) throws -> Void) {
        self.atomicStatePath = basePath + "/atomic-state"
        self.atomicStateKey = key
        self.legacyRecordTable = records
        self.legacyMetadataTable = metadata
        let removeDatabaseOnError = true
        let isReadOnly = false
        let accessChallenge = AccessChallenge(prepare: prepare)
        // BODY
    }
    func syncAtomicStateToFile() {
        try! storeAtomicStateData(JSONEncoder().encode(self.currentAtomicState), atomicStatePath: self.atomicStatePath, atomicStateKey: self.atomicStateKey)
    }
}
func require(_ ok: @autoclosure () -> Bool, _ message: String) { if !ok() { fatalError(message) } }
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let key = AccountManagerAtomicStateKey(deviceKey: Data(repeating: 1, count: 32), deviceSalt: Data(repeating: 2, count: 16))
func directory(_ name: String) throws -> String {
    let path = root.appendingPathComponent(name).appendingPathComponent("accounts-metadata")
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    return path.path
}
let saved = try JSONEncoder().encode(AccountManagerAtomicState<Types>(accessChallengeData: .none))
let encrypted = try directory("encrypted")
try storeAtomicStateData(saved, atomicStatePath: encrypted + "/atomic-state", atomicStateKey: key)
var preparation: [Bool] = []
require(Manager(basePath: encrypted, key: key, prepare: { preparation.append($0) }) != nil, "encrypted install opens")
require(preparation == [false], "encrypted install must never reset secrets")
preparation = []
require(Manager(basePath: encrypted, key: nil, prepare: { preparation.append($0) }) == nil, "missing key must abort")
require(preparation.isEmpty, "key failure cannot prepare/reset secrets")
let corrupt = try directory("corrupt")
try Data("corrupt".utf8).write(to: URL(fileURLWithPath: corrupt + "/atomic-state.enc"))
require(Manager(basePath: corrupt, key: key, prepare: { preparation.append($0) }) == nil, "corrupt ciphertext must abort")
require(preparation.isEmpty, "corruption cannot reset secrets")
let orphan = try directory("orphan")
try FileManager.default.createDirectory(atPath: URL(fileURLWithPath: orphan).deletingLastPathComponent().appendingPathComponent("account-123").path, withIntermediateDirectories: true)
require(Manager(basePath: orphan, key: key, prepare: { preparation.append($0) }) == nil, "orphaned account must abort")
require(preparation.isEmpty, "orphaned data cannot reset secrets")
let legacy = try directory("legacy")
require(Manager(basePath: legacy, key: key, records: LegacyRecords(records: [1]), prepare: { preparation.append($0) }) == nil, "legacy account evidence must abort missing-index recovery")
require(preparation.isEmpty, "legacy account evidence cannot reset secrets")
let locked = try directory("locked")
require(Manager(basePath: locked, key: key, metadata: LegacyMetadata(challenge: .passcode), prepare: { preparation.append($0) }) != nil, "challenge-only install remains recoverable")
require(preparation == [false], "legacy challenge cannot reset secrets")
let fresh = try directory("fresh")
preparation = []
require(Manager(basePath: fresh, key: key, prepare: { preparation.append($0) }) != nil, "fresh install initializes")
require(preparation == [true], "verified fresh install performs cleanup")
require(Manager(basePath: fresh, key: key, prepare: { preparation.append($0) }) != nil, "fresh install reopens")
require(preparation == [true, false], "subsequent launch cannot repeat cleanup")
print("PASS: production initializer handles encrypted/missing-key/corrupt/orphan/legacy/locked/fresh/relaunch storage safely")
