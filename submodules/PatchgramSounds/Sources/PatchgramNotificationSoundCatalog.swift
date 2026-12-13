import Foundation
import CryptoKit
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramLegacyUI

// One entry of the backend-curated notification sound pack. Files are pre-normalized on the
// backend (loudness, <=29 s), so the client stages them by plain copy after a hash check.
public struct PatchgramNotificationSoundCatalogItem: Codable, Equatable {
    public let id: String
    public let title: String
    public let titleRu: String?
    public let url: String
    public let duration: Double
    public let size: Int64
    public let sha256: String?
    public let order: Int32

    public init(id: String, title: String, titleRu: String?, url: String, duration: Double, size: Int64, sha256: String?, order: Int32) {
        self.id = id
        self.title = title
        self.titleRu = titleRu
        self.url = url
        self.duration = duration
        self.size = size
        self.sha256 = sha256
        self.order = order
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case titleRu = "title_ru"
        case url
        case duration
        case size
        case sha256
        case order
    }
}

public struct PatchgramNotificationSoundCatalog: Codable, Equatable {
    public let version: Int32
    public let sounds: [PatchgramNotificationSoundCatalogItem]

    public init(version: Int32, sounds: [PatchgramNotificationSoundCatalogItem]) {
        self.version = version
        self.sounds = sounds
    }
}

public enum PatchgramNotificationSoundCatalogStore {
    private static let cacheDefaultsKey = "patchgram.notificationSounds.catalog"
    private static let maxItems = 200

    // GET PatchgramConst.API.notificationSoundsSnapshotSuffix, derived from the verification snapshot URL so every
    // Patchgram endpoint shares one host and one client-key gate.
    public static var catalogURLString: String {
        let snapshot = PatchgramVerificationConfiguration.snapshotURLString
        let suffix = PatchgramConst.API.verificationSuffix
        guard snapshot.hasSuffix(suffix) else {
            return ""
        }
        return String(snapshot.dropLast(suffix.count)) + PatchgramConst.API.notificationSoundsSnapshotSuffix
    }

    public static var apiRequestHeaders: [String: String]? {
        return PatchgramVerificationConfiguration.apiRequestHeaders
    }

    public static var cached: PatchgramNotificationSoundCatalog? {
        guard let data = UserDefaults.standard.data(forKey: self.cacheDefaultsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(PatchgramNotificationSoundCatalog.self, from: data)
    }

    public static func updateCached(_ catalog: PatchgramNotificationSoundCatalog) {
        let sanitized = PatchgramNotificationSoundCatalog(
            version: catalog.version,
            sounds: Array(catalog.sounds.filter { !$0.id.isEmpty && !$0.url.isEmpty && $0.duration > 0 }.prefix(self.maxItems))
        )
        guard let data = try? JSONEncoder().encode(sanitized) else {
            return
        }
        UserDefaults.standard.set(data, forKey: self.cacheDefaultsKey)
    }

    /// Fetches the catalog metadata now. The hourly sync does this in the background; the picker
    /// calls it on open when the cache is still empty (a fresh install's first minutes), so the
    /// Patchgram section never shows blank just because the first tick has not landed yet.
    /// `completion(changed)` fires on the main queue.
    public static func fetchCatalog(engine: TelegramEngine, completion: @escaping (Bool) -> Void) {
        let finish: (Bool) -> Void = { changed in
            DispatchQueue.main.async {
                completion(changed)
            }
        }
        let configuredUrl = self.catalogURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuredUrl.isEmpty,
              let url = URL(string: configuredUrl),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            finish(false)
            return
        }
        let _ = (patchgramAPIData(url: url.absoluteString, headers: self.apiRequestHeaders)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .single(Data())
        }
        |> take(1)).start(next: { data in
            guard !data.isEmpty, data.count <= 1 * 1024 * 1024,
                  let catalog = try? JSONDecoder().decode(PatchgramNotificationSoundCatalog.self, from: data) else {
                finish(false)
                return
            }
            self.updateCached(catalog)
            finish(true)
        })
    }

    /// Downloads a pack sound and stages it as a usable notification sound. The catalog metadata
    /// is synced hourly, but binaries are pulled lazily — from the picker when its Patchgram
    /// section opens, and retried on selection — so nothing invents a background download queue.
    public static func downloadAndStage(item: PatchgramNotificationSoundCatalogItem, engine: TelegramEngine, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: item.url),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            completion(false)
            return
        }
        let _ = (patchgramAPIData(url: url.absoluteString, headers: self.apiRequestHeaders)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .single(Data())
        }
        |> take(1)).start(next: { data in
            guard !data.isEmpty, data.count <= 2 * 1024 * 1024 else {
                completion(false)
                return
            }
            if let expected = item.sha256?.lowercased(), !expected.isEmpty {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == expected else {
                    completion(false)
                    return
                }
            }
            let fileExtension = (url.pathExtension.isEmpty ? "m4a" : url.pathExtension).lowercased()
            let tempURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pg-sound-\(item.id).\(fileExtension)")
            do {
                try data.write(to: tempURL, options: [.atomic])
            } catch {
                completion(false)
                return
            }
            PatchgramNotificationSoundStore.add(fromURL: tempURL, title: item.title, source: .pack, id: item.id, completion: { result in
                try? FileManager.default.removeItem(at: tempURL)
                switch result {
                case .success:
                    completion(true)
                case .failure:
                    completion(false)
                }
            })
        })
    }
}
