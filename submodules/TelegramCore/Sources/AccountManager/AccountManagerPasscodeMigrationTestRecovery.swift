import Foundation

#if DEBUG
// Explicit developer recovery for the old debug test's interrupted migration.
// It only selects legacy metadata; normal credential migration and passcode
// verification still apply. Existing authority and storage errors deny recovery.
func passcodeMigrationTestRecoveryChallenge(
    current: PostboxAccessChallengeData,
    legacy: PostboxAccessChallengeData,
    isWritable: Bool,
    hasCleanupMarker: Bool,
    arguments: [String],
    resolveManaged: () throws -> PostboxAccessChallengeData?
) throws -> PostboxAccessChallengeData? {
    if arguments.contains("--recover-passcode-migration-test") {
        NSLog("Passcode migration test recovery: writable=\(isWritable), cleanupMarker=\(hasCleanupMarker), currentKind=\(current.passcodeKind?.rawValue ?? "none"), legacyKind=\(legacy.passcodeKind?.rawValue ?? "none")")
    }
    guard isWritable, !hasCleanupMarker,
          arguments.contains("--recover-passcode-migration-test"),
          case .secured = current else {
        return nil
    }
    switch legacy {
    case .numericalPassword(value: "1234"), .numericalPassword(value: "123456"), .plaintextPassword(value: "qwerty"):
        break
    default:
        return nil
    }
    guard try resolveManaged() == nil else {
        return nil
    }
    return legacy
}
#endif
