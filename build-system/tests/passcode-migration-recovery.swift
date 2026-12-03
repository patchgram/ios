import Foundation

#if DEBUG
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ name: String) {
    precondition(value(), name)
    checks += 1
}
let previous = PostboxAccessChallengeData.secured(id: "old", kind: .digits4)
let six = PostboxAccessChallengeData.numericalPassword(value: "123456")
let flag = ["--recover-passcode-migration-test"]
func recovery(current: PostboxAccessChallengeData = previous, legacy: PostboxAccessChallengeData = six, writable: Bool = true, marker: Bool = false, arguments: [String] = flag, authority: PostboxAccessChallengeData? = nil) throws -> PostboxAccessChallengeData? {
    return try passcodeMigrationTestRecoveryChallenge(current: current, legacy: legacy, isWritable: writable, hasCleanupMarker: marker, arguments: arguments, resolveManaged: { authority })
}
let valid = try recovery()
check(valid == six && valid?.passcodeKind == .digits6, "stale 4-digit challenge recovers 6-digit legacy test")
for legacy in [PostboxAccessChallengeData.numericalPassword(value: "1234"), .plaintextPassword(value: "qwerty")] {
    let restored = try recovery(legacy: legacy)
    check(restored == legacy, "other explicit debug test codes recover")
}
let cases: [(String, PostboxAccessChallengeData?)] = [
    ("no launch flag", try recovery(arguments: [])),
    ("read-only or temporary manager", try recovery(writable: false)),
    ("completed cleanup", try recovery(marker: true)),
    ("existing managed authority", try recovery(authority: .secured(id: "current", kind: .digits6))),
    ("authoritative passcode removal", try recovery(authority: PostboxAccessChallengeData.none)),
    ("non-test numerical code", try recovery(legacy: .numericalPassword(value: "654321"))),
    ("non-test alphanumeric code", try recovery(legacy: .plaintextPassword(value: "private"))),
    ("no legacy metadata", try recovery(legacy: .none)),
    ("secured legacy metadata", try recovery(legacy: previous)),
    ("current challenge not secured", try recovery(current: .none))
]
for (name, result) in cases { check(result == nil, name) }
for code in [1, 2] {
    do {
        _ = try passcodeMigrationTestRecoveryChallenge(current: previous, legacy: six, isWritable: true, hasCleanupMarker: false, arguments: flag, resolveManaged: { throw NSError(domain: code == 1 ? "unavailable" : "corrupted", code: code) })
        preconditionFailure("storage errors must reject recovery")
    } catch {
        checks += 1
    }
}
var authorityRead = false
_ = try passcodeMigrationTestRecoveryChallenge(current: previous, legacy: six, isWritable: true, hasCleanupMarker: false, arguments: [], resolveManaged: { authorityRead = true; return nil })
check(!authorityRead, "ordinary launch never queries recovery authority")
print("Passcode test recovery: \(checks) checks passed")
#else
print("Release: debug recovery excluded")
#endif
