import Foundation
import SwiftSignalKit
import Display
import AccountContext

// Patchgram: the cache sizes above come from each account's media index (StorageBox), not from the
// disk, so everything the app keeps outside that index was invisible here while iOS counted it under
// "Documents & Data". These are measured on disk and only shown: none of them is cleared from this
// screen (exported chats are deleted from their own list).

struct PatchgramStorageOtherData: Equatable {
    var exportedChats: Int64 = 0
    var animationCache: Int64 = 0
    var database: Int64 = 0
    var temporaryFiles: Int64 = 0
    var logs: Int64 = 0
    var otherAppData: Int64 = 0
}

/// Opens the list of exported chats. It lives in PatchgramSettingsUI, which depends on this module, so
/// the app sets it once at launch.
public var patchgramStorageUsageMakeExportedChatsScreen: ((AccountContext) -> ViewController?)?

// Same folder as `PatchgramExportedChatsStore.baseDirectory` (PatchgramSettingsUI).
private let exportedChatsDirectoryName = "PatchgramExportedChats"
// `PatchgramExportedChatsStore.makeZip` and the export in progress (`PatchgramChatExportManager`).
private let exportedChatsTemporaryDirectoryNames = ["PatchgramExportedChatShares", "PatchgramChatExports"]

private final class PatchgramDiskSizeCounter {
    // A file reachable by several hard links (MediaBox links a finished `_partial`, a chat export links
    // media-box files) is counted once, at the first path met.
    private var seenInodes = Set<UInt64>()
    private let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    func size(ofPath path: String, excluding excludedPaths: Set<String> = Set()) -> Int64 {
        return self.size(of: URL(fileURLWithPath: path), excluding: excludedPaths)
    }

    private func size(of url: URL, excluding excludedPaths: Set<String>) -> Int64 {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(self.keys), options: []) else {
            return 0
        }
        var total: Int64 = 0
        for item in contents {
            if excludedPaths.contains(item.standardizedFileURL.path) {
                continue
            }
            guard let values = try? item.resourceValues(forKeys: self.keys) else {
                continue
            }
            if values.isSymbolicLink == true {
                continue
            }
            if values.isDirectory == true {
                total += self.size(of: item, excluding: excludedPaths)
                continue
            }
            var info = stat()
            if lstat(item.path, &info) == 0 && info.st_nlink > 1 {
                if !self.seenInodes.insert(UInt64(info.st_ino)).inserted {
                    continue
                }
            }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}

/// Measures the data outside the media index. `rootPath` is the app group's `telegram-data`;
/// `accountBasePaths` are the accounts in the screen's scope (hidden accounts are not listed, so their
/// per-account folders are not measured either).
func patchgramMeasureStorageOtherData(rootPath: String, accountBasePaths: [String]) -> Signal<PatchgramStorageOtherData, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        Queue.concurrentBackgroundQueue().async {
            let counter = PatchgramDiskSizeCounter()
            let fileManager = FileManager.default
            let homePath = NSHomeDirectory()
            let applicationSupportPath = (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path) ?? (homePath + "/Library/Application Support")
            let cachesPath = (fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first?.path) ?? (homePath + "/Library/Caches")
            let temporaryPath = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path
            let appGroupLibraryPath = URL(fileURLWithPath: rootPath).deletingLastPathComponent().appendingPathComponent("Library").path

            func standardized(_ path: String) -> String {
                return URL(fileURLWithPath: path).standardizedFileURL.path
            }

            var result = PatchgramStorageOtherData()

            let exportedChatsPath = standardized(applicationSupportPath + "/" + exportedChatsDirectoryName)
            let exportedChatsTemporaryPaths = exportedChatsTemporaryDirectoryNames.map { standardized(temporaryPath + "/" + $0) }
            result.exportedChats = counter.size(ofPath: exportedChatsPath) + exportedChatsTemporaryPaths.reduce(0, { $0 + counter.size(ofPath: $1) })

            for basePath in accountBasePaths {
                if cancelled.with({ $0 }) {
                    return
                }
                result.animationCache += counter.size(ofPath: basePath + "/postbox/media/animation-cache")
                result.database += counter.size(ofPath: basePath + "/postbox/db")
                result.database += counter.size(ofPath: basePath + "/postbox/media/storage")
                result.database += counter.size(ofPath: basePath + "/postbox/media/cache-storage")
                result.logs += counter.size(ofPath: basePath + "/calls")
                result.logs += counter.size(ofPath: basePath + "/network-telemetry")
            }

            result.temporaryFiles = counter.size(ofPath: temporaryPath, excluding: Set(exportedChatsTemporaryPaths)) + counter.size(ofPath: rootPath + "/temp")
            result.logs += counter.size(ofPath: rootPath + "/logs")

            result.otherAppData += counter.size(ofPath: rootPath + "/accounts-metadata")
            result.otherAppData += counter.size(ofPath: applicationSupportPath, excluding: [exportedChatsPath])
            result.otherAppData += counter.size(ofPath: cachesPath)
            result.otherAppData += counter.size(ofPath: homePath + "/Documents")
            result.otherAppData += counter.size(ofPath: appGroupLibraryPath)

            if cancelled.with({ $0 }) {
                return
            }
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
        }
    }
}
