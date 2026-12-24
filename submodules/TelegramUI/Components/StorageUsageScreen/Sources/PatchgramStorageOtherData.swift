import Foundation
import SwiftSignalKit
import Display
import AccountContext
import PatchgramDemoVideoCache

// Patchgram: the cache sizes above come from each account's media index (StorageBox), not from the
// disk, so everything the app keeps outside that index was invisible here while iOS counted it under
// "Documents & Data". These are measured on disk and only shown. Clearing "Misc" also clears the
// sticker animations and the demo videos; exported chats are deleted from their own list.

struct PatchgramStorageOtherData: Equatable, Codable {
    var exportedChats: Int64 = 0
    var animationCache: Int64 = 0
    var demoVideos: Int64 = 0
    var database: Int64 = 0
    var temporaryFiles: Int64 = 0
    var logs: Int64 = 0
    var otherAppData: Int64 = 0
}

struct PatchgramStorageMeasurement {
    let otherData: PatchgramStorageOtherData
    /// Each account folder's media files, sized as the index sizes them. Nil for the stored sizes: compared with an
    /// index that has changed since, they would name files that are gone.
    let mediaOnDisk: [String: Int64]?
}

/// A smaller difference between the disk and the index is a download in progress or a small service file.
private let minimumUnindexedMediaSize: Int64 = 20 * 1024 * 1024

func patchgramStorageAccountFolder(basePath: String) -> String {
    return (basePath as NSString).lastPathComponent
}

/// The media files that the index does not know, by account folder: the cache sizes above leave them out, and the
/// clearing cannot find them. Only the accounts present in both are compared.
func patchgramUnindexedMedia(onDisk: [String: Int64], indexed: [String: Int64]) -> [String: Int64] {
    var result: [String: Int64] = [:]
    for (folder, size) in onDisk {
        if let indexedSize = indexed[folder], size - indexedSize >= minimumUnindexedMediaSize {
            result[folder] = size - indexedSize
        }
    }
    return result
}

/// Opens the list of exported chats. It lives in PatchgramSettingsUI, which depends on this module, so
/// the app sets it once at launch.
public var patchgramStorageUsageMakeExportedChatsScreen: ((AccountContext) -> ViewController?)?

// Same folder as `PatchgramExportedChatsStore.baseDirectory` (PatchgramSettingsUI).
private let exportedChatsDirectoryName = "PatchgramExportedChats"
// `PatchgramExportedChatsStore.makeZip` and the export in progress (`PatchgramChatExportManager`).
private let exportedChatsTemporaryDirectoryNames = ["PatchgramExportedChatShares", "PatchgramChatExports"]

// The last measured sizes, so that a screen opened again shows them at once instead of an empty section.
// Keyed by the measured accounts' folder names: the container's path changes with every install.
private let lastMeasurementsKey = "patchgram.storageUsage.otherData"

private func lastMeasurementScope(accountBasePaths: [String]) -> String {
    return accountBasePaths.map { patchgramStorageAccountFolder(basePath: $0) }.sorted().joined(separator: ",")
}

private func storedLastMeasurement(scope: String) -> PatchgramStorageOtherData? {
    guard let data = UserDefaults.standard.dictionary(forKey: lastMeasurementsKey)?[scope] as? Data else {
        return nil
    }
    return try? JSONDecoder().decode(PatchgramStorageOtherData.self, from: data)
}

private let storeLastMeasurementLock = NSLock()

private func storeLastMeasurement(_ value: PatchgramStorageOtherData, scope: String) {
    guard let data = try? JSONEncoder().encode(value) else {
        return
    }
    storeLastMeasurementLock.lock()
    defer {
        storeLastMeasurementLock.unlock()
    }
    var measurements = UserDefaults.standard.dictionary(forKey: lastMeasurementsKey) ?? [:]
    measurements[scope] = data
    UserDefaults.standard.set(measurements, forKey: lastMeasurementsKey)
}

/// Measures the data outside the media index. `rootPath` is the app group's `telegram-data`;
/// `accountBasePaths` are the accounts in the screen's scope (hidden accounts are not listed, so their
/// per-account folders are not measured either). Sends the last stored sizes of the same accounts first, if any,
/// then the measured ones.
func patchgramMeasureStorageOtherData(rootPath: String, accountBasePaths: [String]) -> Signal<PatchgramStorageMeasurement, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        // A person is waiting for these numbers: at the background priority the same walk took 5-6 times longer.
        DispatchQueue.global(qos: .userInitiated).async {
            let scope = lastMeasurementScope(accountBasePaths: accountBasePaths)
            if let stored = storedLastMeasurement(scope: scope) {
                subscriber.putNext(PatchgramStorageMeasurement(otherData: stored, mediaOnDisk: nil))
            }

            let counter = PatchgramDiskSizeCounter(isCancelled: { cancelled.with({ $0 }) })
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
            var mediaOnDisk: [String: Int64] = [:]

            let exportedChatsPath = standardized(applicationSupportPath + "/" + exportedChatsDirectoryName)
            let exportedChatsTemporaryPaths = exportedChatsTemporaryDirectoryNames.map { standardized(temporaryPath + "/" + $0) }
            result.exportedChats = counter.size(ofPath: exportedChatsPath) + exportedChatsTemporaryPaths.reduce(0, { $0 + counter.size(ofPath: $1) })

            for basePath in accountBasePaths {
                if cancelled.with({ $0 }) {
                    return
                }
                let mediaPath = basePath + "/postbox/media"
                let animationCachePath = mediaPath + "/animation-cache"
                let demoVideosPath = PatchgramDemoVideoCache.directoryPath(accountBasePath: basePath)
                let databasePaths = [basePath + "/postbox/db", mediaPath + "/storage", mediaPath + "/cache-storage"]
                let logPaths = [basePath + "/calls", basePath + "/network-telemetry"]

                result.animationCache += counter.size(ofPath: animationCachePath)
                result.demoVideos += counter.size(ofPath: demoVideosPath)
                result.database += databasePaths.reduce(0, { $0 + counter.size(ofPath: $1) })
                result.logs += logPaths.reduce(0, { $0 + counter.size(ofPath: $1) })
                mediaOnDisk[patchgramStorageAccountFolder(basePath: basePath)] = counter.size(ofPath: mediaPath, excluding: Set(([animationCachePath] + databasePaths).map(standardized)), asIndexed: true)
                // Whatever else the account's folder holds.
                result.otherAppData += counter.size(ofPath: basePath, excluding: Set(([mediaPath, demoVideosPath] + databasePaths + logPaths).map(standardized)))
            }

            result.temporaryFiles = counter.size(ofPath: temporaryPath, excluding: Set(exportedChatsTemporaryPaths)) + counter.size(ofPath: rootPath + "/temp")
            result.logs += counter.size(ofPath: rootPath + "/logs")

            // Whatever else the root holds, such as the share extension's story copies. No account's folder: those in the
            // scope are measured above, and a hidden account's size must not show here.
            let accountPaths = ((try? fileManager.contentsOfDirectory(atPath: rootPath)) ?? []).filter { $0.hasPrefix("account-") }.map { rootPath + "/" + $0 }
            result.otherAppData += counter.size(ofPath: rootPath, excluding: Set((accountPaths + [rootPath + "/temp", rootPath + "/logs"]).map(standardized)))
            // An install without an app group keeps the group's folders inside Application Support (`AppDelegate`): the
            // accounts' data would be counted here again, the whole media cache with it.
            result.otherAppData += counter.size(ofPath: applicationSupportPath, excluding: [exportedChatsPath, standardized(rootPath), standardized(appGroupLibraryPath)])
            result.otherAppData += counter.size(ofPath: cachesPath)
            result.otherAppData += counter.size(ofPath: homePath + "/Documents")
            result.otherAppData += counter.size(ofPath: appGroupLibraryPath)

            if cancelled.with({ $0 }) {
                return
            }
            storeLastMeasurement(result, scope: scope)
            subscriber.putNext(PatchgramStorageMeasurement(otherData: result, mediaOnDisk: mediaOnDisk))
            subscriber.putCompletion()
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
        }
    }
}
