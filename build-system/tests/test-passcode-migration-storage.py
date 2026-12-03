#!/usr/bin/env python3
"""Run the production debug-test commit against actual encrypted state storage."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
ACCOUNT = ROOT / "submodules/TelegramCore/Sources/AccountManager"
implementation = (ACCOUNT / "AccountManagerImpl.swift").read_text()
test_body = implementation.split("fileprivate func testPasscodeMigration(", 1)[1].split("private func cleanPasscodeMetadataIfNeeded", 1)[0]
commit = [line.strip() for line in test_body.splitlines()
          if "try atomicStateData.write(" in line or "try storeAtomicStateData(atomicStateData," in line]
assert len(commit) == 1, "Expected exactly one production debug-test state commit"
commit = commit[0].replace("self.atomicStatePath", "atomicStatePath").replace("self.atomicStateKey", "atomicStateKey")

fixture = r'''
import Foundation
private var checks = 0
private func check(_ value: @autoclosure () -> Bool, _ name: String) {
    precondition(value(), name)
    checks += 1
}
private func commitTest(_ atomicStateData: Data, atomicStatePath: String, atomicStateKey: AccountManagerAtomicStateKey?) throws {
    COMMIT_EXPRESSION
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let path = root.appendingPathComponent("atomic-state").path
let key = AccountManagerAtomicStateKey(deviceKey: Data(repeating: 1, count: 32), deviceSalt: Data(repeating: 2, count: 32))
let four = Data(#"{"records":["account-a","account-b"],"currentRecordId":"account-b","accessChallengeData":{"numericalPassword":"1234"}}"#.utf8)
let six = Data(#"{"records":["account-a","account-b"],"currentRecordId":"account-b","accessChallengeData":{"numericalPassword":"123456"}}"#.utf8)
// Model the first migrated 4-digit test already persisted by the normal app.
try storeAtomicStateData(four, atomicStatePath: path, atomicStateKey: key)
try commitTest(six, atomicStatePath: path, atomicStateKey: key)
let loaded = try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key)
check(loaded == six, "second test must replace the authoritative encrypted 4-digit state")
check(!FileManager.default.fileExists(atPath: path), "test must not leave a plaintext account index")
let sealed = try Data(contentsOf: URL(fileURLWithPath: path + ".enc"))
check(AccountManagerAtomicStateProtection.open(sealed, key: key.symmetricKey) == six, "encrypted snapshot contains the new challenge and unchanged accounts")
try commitTest(four, atomicStatePath: path, atomicStateKey: key)
let reversed = try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key)
check(reversed == four, "6 to 4 transition works too")
do {
    try commitTest(six, atomicStatePath: path, atomicStateKey: nil)
    preconditionFailure("missing key must reject the test commit")
} catch AccountManagerAtomicStateStorageError.keyUnavailable {
    checks += 1
}
let afterFailure = try loadAtomicStateData(atomicStatePath: path, atomicStateKey: key)
check(afterFailure == four, "failed commit preserves the previous account index")
print("Real encrypted passcode-test storage: \(checks) checks passed")
'''.replace("COMMIT_EXPRESSION", commit)

with tempfile.TemporaryDirectory(prefix="patchgram-passcode-storage-") as directory:
    temporary = Path(directory)
    main = temporary / "main.swift"
    main.write_text(fixture)
    executable = temporary / "storage-check"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5",
                    str(ACCOUNT / "AccountManagerAtomicStateProtection.swift"),
                    str(ACCOUNT / "AccountManagerAtomicStateStorage.swift"), str(main),
                    "-o", str(executable)], check=True, cwd=ROOT)
    subprocess.run([str(executable)], check=True, cwd=ROOT)
