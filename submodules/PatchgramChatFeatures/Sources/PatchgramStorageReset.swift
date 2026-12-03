import Foundation

/// Offline recovery only: call before constructing any account or account-manager database.
public enum PatchgramStorageReset {
    public static let metadataKey = "patchgram.resetMetadataRequested"
    public static let cacheKey = "patchgram.resetCacheRequested"

    public static func requested(defaults: UserDefaults = .standard) -> Bool {
        return defaults.bool(forKey: metadataKey) || defaults.bool(forKey: cacheKey)
    }

    /// Cache recovery preserves the shared preferences database, account index, and local keys.
    /// A Postbox database is reset only if its account has a saved authorization backup.
    public static func perform(rootPath: String, metadata: Bool, cache: Bool, recoverableAccounts: Set<String>, fileManager: FileManager = .default) throws {
        let root = URL(fileURLWithPath: rootPath).standardizedFileURL.resolvingSymlinksInPath()
        var paths: [String] = []
        // Do not include this database in cache recovery: it contains Patchgram feature settings.
        if metadata {
            paths.append("accounts-metadata/db")
        }
        if cache {
            paths += ["accounts-metadata/media", "accounts-metadata/spotlight"]
            for name in try fileManager.contentsOfDirectory(atPath: root.path) {
                guard name.hasPrefix("account-"), UInt64(name.dropFirst("account-".count)) != nil else {
                    continue
                }
                if recoverableAccounts.contains(name) {
                    paths.append("\(name)/postbox/db")
                }
                paths.append("\(name)/postbox/media")
            }
        }
        // Validate the entire plan before deleting anything; never traverse an unexpected symlink.
        let targets = try paths.compactMap { path -> URL? in
            var url = root
            for component in path.split(separator: "/") {
                url.appendPathComponent(String(component))
                if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                   attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
            }
            return fileManager.fileExists(atPath: url.path) ? url : nil
        }
        for target in targets {
            try fileManager.removeItem(at: target)
        }
    }
}
