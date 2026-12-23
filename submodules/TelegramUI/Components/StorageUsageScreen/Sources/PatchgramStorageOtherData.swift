import Foundation
import SwiftSignalKit
import Display
import AccountContext

// Patchgram: the cache sizes above come from each account's media index (StorageBox), not from the
// disk, so everything the app keeps outside that index was invisible here while iOS counted it under
// "Documents & Data". These are measured on disk and only shown: none of them is cleared from this
// screen (exported chats are deleted from their own list).

struct PatchgramStorageOtherData: Equatable, Codable {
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

// The last measured sizes, so that a screen opened again shows them at once instead of an empty section.
// Keyed by the measured accounts' folder names: the container's path changes with every install.
private let lastMeasurementsKey = "patchgram.storageUsage.otherData"

private func lastMeasurementScope(accountBasePaths: [String]) -> String {
    return accountBasePaths.map { ($0 as NSString).lastPathComponent }.sorted().joined(separator: ",")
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
func patchgramMeasureStorageOtherData(rootPath: String, accountBasePaths: [String]) -> Signal<PatchgramStorageOtherData, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        // A person is waiting for these numbers: at the background priority the same walk took 5-6 times longer.
        DispatchQueue.global(qos: .userInitiated).async {
            let scope = lastMeasurementScope(accountBasePaths: accountBasePaths)
            if let stored = storedLastMeasurement(scope: scope) {
                subscriber.putNext(stored)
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
            storeLastMeasurement(result, scope: scope)
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return ActionDisposable {
            let _ = cancelled.swap(true)
        }
    }
}
