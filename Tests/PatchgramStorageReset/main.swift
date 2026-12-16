import Foundation

let manager = FileManager.default
let base = manager.temporaryDirectory.appendingPathComponent("patchgram-reset-tests-\(UUID().uuidString)")
try manager.createDirectory(at: base, withIntermediateDirectories: true)
defer { try? manager.removeItem(at: base) }

func seed(_ name: String) throws -> URL {
    let root = base.appendingPathComponent(name)
    for path in ["accounts-metadata/db/settings", "accounts-metadata/guard_db/guard", "accounts-metadata/atomic-state", "accounts-metadata/media/file", "accounts-metadata/spotlight/index", "account-1/postbox/db/messages", "account-1/postbox/media/animation-cache/frame", "account-1/key", "account-2/postbox/db/messages", "account-2/postbox/media/file", "account-other/postbox/media/file", "soundpad/recording", ".tempkey"] {
        let target = root.appendingPathComponent(path)
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: target)
    }
    return root
}
func exists(_ root: URL, _ path: String) -> Bool {
    return manager.fileExists(atPath: root.appendingPathComponent(path).path)
}

let cache = try seed("cache")
let settingsBefore = try Data(contentsOf: cache.appendingPathComponent("accounts-metadata/db/settings"))
try PatchgramStorageReset.perform(rootPath: cache.path, metadata: false, cache: true, recoverableAccounts: ["account-1"])
let settingsAfter = try Data(contentsOf: cache.appendingPathComponent("accounts-metadata/db/settings"))
precondition(settingsBefore == settingsAfter)
for path in ["accounts-metadata/atomic-state", "accounts-metadata/guard_db/guard", "account-1/key", "account-2/postbox/db/messages", "account-other/postbox/media/file", "soundpad/recording", ".tempkey"] { precondition(exists(cache, path), path) }
for path in ["account-1/postbox/db", "account-1/postbox/media", "account-2/postbox/media", "accounts-metadata/media", "accounts-metadata/spotlight"] { precondition(!exists(cache, path), path) }
try PatchgramStorageReset.perform(rootPath: cache.path, metadata: false, cache: true, recoverableAccounts: ["account-1"])

// A failed key or index check means there is no verified authorization backup.
let unavailable = try seed("unavailable")
let protectedPaths = ["accounts-metadata/atomic-state.enc", ".tempkeyEncrypted", ".tempkeyEncryptedShared"]
for path in protectedPaths {
    try Data(path.utf8).write(to: unavailable.appendingPathComponent(path))
}
try PatchgramStorageReset.perform(rootPath: unavailable.path, metadata: false, cache: true, recoverableAccounts: [])
for path in protectedPaths + ["accounts-metadata/db/settings", "account-1/postbox/db/messages", "account-2/postbox/db/messages"] {
    let data = try Data(contentsOf: unavailable.appendingPathComponent(path))
    precondition(data == Data(path.utf8), path)
}
for path in ["account-1/postbox/media", "account-2/postbox/media", "accounts-metadata/media"] {
    precondition(!exists(unavailable, path), path)
}

let metadata = try seed("metadata")
try PatchgramStorageReset.perform(rootPath: metadata.path, metadata: true, cache: false, recoverableAccounts: [])
precondition(!exists(metadata, "accounts-metadata/db"))
for path in ["accounts-metadata/atomic-state", "account-1/postbox/db/messages", "account-1/postbox/media/animation-cache/frame", "accounts-metadata/media/file"] { precondition(exists(metadata, path), path) }

let link = try seed("symlink")
try manager.removeItem(at: link.appendingPathComponent("account-1/postbox/media"))
try manager.createSymbolicLink(at: link.appendingPathComponent("account-1/postbox/media"), withDestinationURL: metadata)
do {
    try PatchgramStorageReset.perform(rootPath: link.path, metadata: true, cache: true, recoverableAccounts: ["account-1"])
    fatalError("Symlink accepted")
} catch {
    precondition(exists(link, "accounts-metadata/db/settings"))
    precondition(exists(link, "account-1/postbox/db/messages"))
    precondition(exists(metadata, "accounts-metadata/atomic-state"))
}
print("PASS: settings and account keys preserved; cache and metadata scopes; retry; symlink preflight")
