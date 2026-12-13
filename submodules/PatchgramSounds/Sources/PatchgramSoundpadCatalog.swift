import Foundation
import CryptoKit
import SwiftSignalKit
import TelegramCore
import PatchgramLegacyUI

// One entry of the backend-curated soundpad pack. `defaultEmojiFileId` is a Telegram custom-emoji
// document id shown until the user assigns their own; ids above 2^53 travel as JSON strings.
public struct PatchgramSoundpadCatalogItem: Codable, Equatable {
    public let id: String
    public let title: String
    public let titleRu: String?
    public let url: String
    public let duration: Double
    public let size: Int64
    public let sha256: String?
    public let order: Int32
    public let defaultEmojiFileId: Int64?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case titleRu = "title_ru"
        case url
        case duration
        case size
        case sha256
        case order
        case defaultEmojiFileId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.titleRu = try container.decodeIfPresent(String.self, forKey: .titleRu)
        self.url = try container.decode(String.self, forKey: .url)
        self.duration = try container.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        self.size = try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        self.sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
        self.order = try container.decodeIfPresent(Int32.self, forKey: .order) ?? 0
        if let value = try? container.decode(Int64.self, forKey: .defaultEmojiFileId) {
            self.defaultEmojiFileId = value
        } else if let value = try? container.decode(String.self, forKey: .defaultEmojiFileId), let parsed = Int64(value) {
            self.defaultEmojiFileId = parsed
        } else {
            self.defaultEmojiFileId = nil
        }
    }
}

public struct PatchgramSoundpadCatalog: Codable, Equatable {
    public let version: Int32
    public let sounds: [PatchgramSoundpadCatalogItem]
}

public enum PatchgramSoundpadCatalogStore {
    private static let cacheDefaultsKey = "patchgram.soundpad.catalog"

    // GET PatchgramConst.API.callSoundsSnapshotSuffix, derived from the verification snapshot URL like every other
    // Patchgram endpoint.
    public static var catalogURLString: String {
        let snapshot = PatchgramVerificationConfiguration.snapshotURLString
        let suffix = PatchgramConst.API.verificationSuffix
        guard snapshot.hasSuffix(suffix) else {
            return ""
        }
        return String(snapshot.dropLast(suffix.count)) + PatchgramConst.API.callSoundsSnapshotSuffix
    }

    public static var apiRequestHeaders: [String: String]? {
        return PatchgramVerificationConfiguration.apiRequestHeaders
    }

    public static var cached: PatchgramSoundpadCatalog? {
        guard let data = UserDefaults.standard.data(forKey: self.cacheDefaultsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(PatchgramSoundpadCatalog.self, from: data)
    }

    public static func updateCached(_ catalog: PatchgramSoundpadCatalog) {
        guard let data = try? JSONEncoder().encode(catalog) else {
            return
        }
        UserDefaults.standard.set(data, forKey: self.cacheDefaultsKey)
    }

    public static func verifies(_ data: Data, against item: PatchgramSoundpadCatalogItem) -> Bool {
        guard !data.isEmpty, data.count <= 2 * 1024 * 1024 else {
            return false
        }
        if let expected = item.sha256?.lowercased(), !expected.isEmpty {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return digest == expected
        }
        return true
    }

    private static func packFileName(for item: PatchgramSoundpadCatalogItem, url: URL) -> String {
        let fileExtension = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
        return "\(item.id).\(fileExtension)"
    }

    /// Fetches the catalog and (optionally) stages missing or changed pack files. The hourly sync
    /// runs this in the background; the soundpad screens run it on open, so a freshly enabled
    /// feature fills with sounds immediately rather than waiting for the next hourly tick.
    /// `completion(changed)` fires on the main queue.
    public static func fetchAndStage(engine: TelegramEngine, downloadFiles: Bool, completion: @escaping (Bool) -> Void) {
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
        let headers = self.apiRequestHeaders
        let _ = (patchgramAPIData(url: url.absoluteString, headers: headers)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .single(Data())
        }
        |> take(1)).start(next: { data in
            guard !data.isEmpty, data.count <= 1 * 1024 * 1024,
                  let catalog = try? JSONDecoder().decode(PatchgramSoundpadCatalog.self, from: data) else {
                finish(false)
                return
            }
            self.updateCached(catalog)

            let items = catalog.sounds.filter { !$0.id.isEmpty && !$0.url.isEmpty && $0.duration > 0 && $0.duration <= PatchgramSoundpadStore.maximumDuration }
            PatchgramSoundpadStore.prunePackSounds(keepingIds: Set(items.map { $0.id }))

            guard downloadFiles else {
                finish(false)
                return
            }

            let hidden = PatchgramSoundpadStore.hiddenPackIds()
            let stagedSounds = PatchgramSoundpadStore.list().filter { $0.source == .pack && PatchgramSoundpadStore.isStaged($0) }
            let stagedById = Dictionary(uniqueKeysWithValues: stagedSounds.map { ($0.id, $0) })

            var pending: [(PatchgramSoundpadCatalogItem, URL)] = []
            for item in items {
                if hidden.contains(item.id) {
                    continue
                }
                guard let itemURL = URL(string: item.url),
                      itemURL.scheme?.lowercased() == "https",
                      itemURL.host?.isEmpty == false else {
                    continue
                }
                // Same content already on disk: metadata refresh only. A changed hash means the
                // backend re-encoded the audio — fall through to a fresh download.
                if let staged = stagedById[item.id], item.sha256 == nil || staged.sha256 == item.sha256 {
                    PatchgramSoundpadStore.registerPackSound(id: item.id, title: item.title, duration: item.duration, emojiFileId: item.defaultEmojiFileId, fileName: staged.fileName, order: item.order, sha256: staged.sha256)
                    continue
                }
                pending.append((item, itemURL))
            }
            // Sequential on purpose: a handful of small files, flat memory profile.
            self.stageNext(pending: pending, index: 0, engine: engine, headers: headers, changed: false, finish: finish)
        })
    }

    private static func stageNext(pending: [(PatchgramSoundpadCatalogItem, URL)], index: Int, engine: TelegramEngine, headers: [String: String]?, changed: Bool, finish: @escaping (Bool) -> Void) {
        guard index < pending.count else {
            finish(changed)
            return
        }
        let (item, itemURL) = pending[index]
        let _ = (patchgramAPIData(url: itemURL.absoluteString, headers: headers)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .single(Data())
        }
        |> take(1)).start(next: { data in
            var staged = false
            if self.verifies(data, against: item), let directory = PatchgramSoundpadStore.packFileDirectory() {
                let fileName = self.packFileName(for: item, url: itemURL)
                if (try? data.write(to: directory.appendingPathComponent(fileName), options: [.atomic])) != nil {
                    PatchgramSoundpadStore.registerPackSound(id: item.id, title: item.title, duration: item.duration, emojiFileId: item.defaultEmojiFileId, fileName: fileName, order: item.order, sha256: item.sha256)
                    staged = true
                }
            }
            self.stageNext(pending: pending, index: index + 1, engine: engine, headers: headers, changed: changed || staged, finish: finish)
        })
    }
}
