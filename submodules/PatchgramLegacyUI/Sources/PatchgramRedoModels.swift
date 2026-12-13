import CryptoKit
import Foundation
import SwiftSignalKit
import TelegramCore

/// A Redo model an administrator granted to a Telegram account.
public struct PatchgramRedoGrantedModel: Codable, Equatable {
    /// The model's 3D recipe (see PatchgramRedoScene).
    public struct Scene: Codable, Equatable {
        public let url: String
        public let size: Int
        public let sha256: String
    }

    /// How the granted gift is presented, as set per grant in the admin panel. Unset fields fall
    /// back to the defaults of the concept gift.
    public struct Gift: Codable, Equatable {
        public let number: Int32?
        public let valueCents: Int64?
        public let issued: Int32?
        public let total: Int32?
        public let rarityPermille: Int32?
        /// Usernames credited as "released by", without "@". Absent means no credit line.
        public let releasedBy: [String]?

        private enum CodingKeys: String, CodingKey {
            case number
            case valueCents = "value_cents"
            case issued
            case total
            case rarityPermille = "rarity_permille"
            case releasedBy = "released_by"
        }
    }

    public let id: String
    public let title: String
    public let titleRu: String?
    /// The drawn .tgs every model has. Shown when there is no recipe.
    public let url: String?
    public let size: Int?
    public let sha256: String?
    public let order: Int
    /// The 3D recipe; a model without one is drawn only and shows its .tgs instead.
    public let scene: Scene?
    public let gift: Gift?
    /// "owner" when the grant is shown only in its owner's own profile; absent for everyone.
    public let visibility: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case titleRu = "title_ru"
        case url
        case size
        case sha256
        case order
        case scene
        case gift
        case visibility
    }

    /// Whether this gift shows in a profile opened by its owner (`viewerIsOwner`) or by anyone
    /// else. The list is public, so an owner-only grant is kept out of other users' profiles here.
    public func isVisible(viewerIsOwner: Bool) -> Bool {
        switch self.visibility {
        case nil, "public":
            return true
        case "owner":
            return viewerIsOwner
        default:
            return false
        }
    }

    public func localizedTitle(languageCode: String) -> String {
        if languageCode.hasPrefix("ru"), let titleRu = self.titleRu, !titleRu.isEmpty {
            return titleRu
        }
        return self.title
    }
}

/// A Redo gift its owner pinned on their profile. `after` counts the profile's Telegram gifts in
/// front of it, so the place holds for viewers who see fewer Redo gifts than the owner (the
/// built-in model and owner-only grants show only to the owner). A layout lists the pinned Redo
/// gifts in display order, which decides between gifts with the same `after`.
public struct PatchgramRedoLayoutEntry: Codable, Equatable {
    /// The layout id of the client's built-in Redo, which is no catalog model.
    public static let builtinId = ":builtin"

    public let id: String
    public let after: Int

    public init(id: String, after: Int) {
        self.id = id
        self.after = after
    }
}

public enum PatchgramRedoLayout {
    /// Merges Redo gifts into the profile's Telegram gifts, the first `pinnedCount` of which are
    /// pinned. A pinned Redo gift (one in `layout`) goes in front of the Telegram gift its `after`
    /// counts to, at most to the end of the pinned ones; every other Redo gift goes right after the
    /// pinned gifts, in the order given.
    public static func arrange<T>(gifts: [T], pinnedCount: Int, redo: [(id: String, item: T)], layout: [PatchgramRedoLayoutEntry]) -> [T] {
        let pinnedCount = min(max(pinnedCount, 0), gifts.count)
        let places = Dictionary(layout.enumerated().map { ($0.element.id, (rank: $0.offset, after: $0.element.after)) }, uniquingKeysWith: { first, _ in first })
        var slots: [[T]] = Array(repeating: [], count: gifts.count + 1)
        let pinned = redo.compactMap { entry -> (rank: Int, after: Int, item: T)? in
            guard let place = places[entry.id] else {
                return nil
            }
            return (place.rank, place.after, entry.item)
        }.sorted { $0.rank < $1.rank }
        for entry in pinned {
            slots[min(max(entry.after, 0), pinnedCount)].append(entry.item)
        }
        for entry in redo where places[entry.id] == nil {
            slots[pinnedCount].append(entry.item)
        }
        var result: [T] = []
        result.reserveCapacity(gifts.count + redo.count)
        for index in 0 ..< slots.count {
            result.append(contentsOf: slots[index])
            if index < gifts.count {
                result.append(gifts[index])
            }
        }
        return result
    }

    /// The layout a merged list describes: each pinned Redo gift (an id in `pinned`; nil ids are
    /// Telegram gifts) with the number of Telegram gifts in front of it, in list order.
    public static func layout(of ids: [String?], pinned: Set<String>) -> [PatchgramRedoLayoutEntry] {
        var result: [PatchgramRedoLayoutEntry] = []
        var gifts = 0
        for id in ids {
            if let id {
                if pinned.contains(id) {
                    result.append(PatchgramRedoLayoutEntry(id: id, after: gifts))
                }
            } else {
                gifts += 1
            }
        }
        return result
    }
}

private struct PatchgramRedoGrantedResponse: Decodable {
    let models: [PatchgramRedoGrantedModel]
    /// Absent from servers that predate layouts.
    let layout: [PatchgramRedoLayoutEntry]?
}

/// Granted Redo models per Telegram user, and their downloaded recipes.
///
/// An administrator grants models to a Telegram user (GET PatchgramConst.API.redoModelsGrantedPrefix + <telegram id>);
/// they are gifts in that user's profile, so the list is fetched for the signed-in accounts and for
/// every profile opened. A model counts as available once its recipe is on disk, matches the
/// advertised size and SHA-256 and decodes. The last confirmed list of a signed-in account is kept
/// so its profile does not empty out while offline; other users' lists live for the session. A
/// successful fetch replaces the list, which is how a revoked or hidden grant disappears.
public enum PatchgramRedoModelStore {
    private static let maximumFileSize = 64 * 1024
    private static let maximumDrawnFileSize = 512 * 1024
    private static let maximumModels = 500
    private static let defaultsKey = "patchgram.redoModels.v2"
    private static let layoutDefaultsKey = "patchgram.redoLayouts.v1"
    private static let maximumLayoutEntries = 128

    private static let state = Atomic<[Int64: [PatchgramRedoGrantedModel]]>(value: loadPersisted())
    private static let statePromise = ValuePromise<[Int64: [PatchgramRedoGrantedModel]]>(loadPersisted(), ignoreRepeated: true)
    private static let fetchQueue = Queue(name: "Patchgram.RedoModels")
    /// When each user's list was last requested, so opening a profile repeatedly costs one request
    /// a minute (the server caches the list for as long).
    private static let lastRequest = Atomic<[Int64: Double]>(value: [:])
    private static let persistedAccounts = Atomic<Set<Int64>>(value: Set(loadPersisted().keys))
    /// Each user's arrangement of their Redo gifts on their profile, as last confirmed.
    private static let layouts = Atomic<[Int64: [PatchgramRedoLayoutEntry]]>(value: loadPersistedLayouts())
    private static let layoutsPromise = ValuePromise<[Int64: [PatchgramRedoLayoutEntry]]>(loadPersistedLayouts(), ignoreRepeated: true)

    public static func grantedURLString(telegramId: Int64) -> String {
        let suffix = PatchgramConst.API.verificationSuffix
        let snapshot = PatchgramVerificationConfiguration.snapshotURLString
        guard snapshot.hasSuffix(suffix) else {
            return ""
        }
        return String(snapshot.dropLast(suffix.count)) + PatchgramConst.API.redoModelsGrantedPrefix + "\(telegramId)"
    }

    /// Models ready to show for an account, in catalog order.
    public static func availableModels(accountId: Int64) -> [PatchgramRedoGrantedModel] {
        return self.state.with { $0[accountId] ?? [] }.filter { self.localPath(for: $0) != nil }
    }

    public static func availableModelsSignal(accountId: Int64) -> Signal<[PatchgramRedoGrantedModel], NoError> {
        return self.statePromise.get()
        |> map { state -> [PatchgramRedoGrantedModel] in
            return (state[accountId] ?? []).filter { self.localPath(for: $0) != nil }
        }
        |> distinctUntilChanged
    }

    /// The Redo gifts the user pinned on their profile, in order; empty when none are.
    public static func layout(accountId: Int64) -> [PatchgramRedoLayoutEntry] {
        return self.layouts.with { $0[accountId] ?? [] }
    }

    public static func layoutSignal(accountId: Int64) -> Signal<[PatchgramRedoLayoutEntry], NoError> {
        return self.layoutsPromise.get()
        |> map { layouts -> [PatchgramRedoLayoutEntry] in
            return layouts[accountId] ?? []
        }
        |> distinctUntilChanged
    }

    /// Takes a layout the owner just saved, so their profile shows it before the next refresh.
    public static func updateLayout(accountId: Int64, layout: [PatchgramRedoLayoutEntry]) {
        self.publishLayout(accountId: accountId, layout: layout, persist: self.persistedAccounts.with { $0.contains(accountId) })
    }

    public static func localPath(for model: PatchgramRedoGrantedModel) -> String? {
        guard let url = self.fileURL(for: model), FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url.path
    }

    /// The drawn .tgs of a model without a recipe, once it is on disk.
    public static func drawnPath(modelId: String) -> String? {
        let model = self.state.with { state in
            state.values.lazy.compactMap { $0.first(where: { $0.id == modelId }) }.first
        }
        guard let model, model.scene == nil else {
            return nil
        }
        return self.localPath(for: model)
    }

    /// A model granted to a user, as last confirmed.
    public static func model(accountId: Int64, modelId: String) -> PatchgramRedoGrantedModel? {
        return self.state.with { $0[accountId]?.first(where: { $0.id == modelId }) }
    }

    /// The recipe file of a model any signed-in account holds.
    public static func localPath(modelId: String) -> String? {
        let model = self.state.with { state in
            state.values.lazy.compactMap { $0.first(where: { $0.id == modelId }) }.first
        }
        guard let model, model.scene != nil else {
            return nil
        }
        return self.localPath(for: model)
    }

    /// Refreshes a user's grants unless they were requested within the last minute.
    public static func refreshIfNeeded(accountId: Int64, persist: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        var stale = false
        let _ = self.lastRequest.modify { current in
            var current = current
            if now - (current[accountId] ?? 0.0) > 60.0 {
                current[accountId] = now
                stale = true
            }
            return current
        }
        if stale {
            self.refresh(accountId: accountId, persist: persist)
        }
    }

    /// Refreshes a user's grants and downloads the recipes it is missing. `persist` keeps the list
    /// across launches (signed-in accounts only). Completes on the main queue with whether anything
    /// changed.
    public static func refresh(accountId: Int64, persist: Bool = true, completion: ((Bool) -> Void)? = nil) {
        let finish: (Bool) -> Void = { changed in
            DispatchQueue.main.async {
                completion?(changed)
            }
        }
        let configured = self.grantedURLString(telegramId: accountId)
        guard accountId > 0, let url = URL(string: configured), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
            finish(false)
            return
        }
        let headers = PatchgramVerificationConfiguration.apiRequestHeaders
        let _ = (patchgramAPIData(url: url.absoluteString, headers: headers)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Data?, NoError> in
            return .single(nil)
        }
        |> take(1)
        |> deliverOn(self.fetchQueue)).start(next: { data in
            guard let data, data.count <= 1024 * 1024,
                  let response = try? JSONDecoder().decode(PatchgramRedoGrantedResponse.self, from: data) else {
                // Offline or a server error: keep the last confirmed list.
                finish(false)
                return
            }
            let models = Array(response.models
                .filter { model in
                    guard self.isValidId(model.id) else {
                        return false
                    }
                    if let scene = model.scene {
                        return scene.size > 0 && scene.size <= self.maximumFileSize && scene.sha256.count == 64
                    }
                    // Drawn only: its .tgs is what the profile shows.
                    guard let size = model.size, let sha256 = model.sha256, model.url != nil else {
                        return false
                    }
                    return size > 0 && size <= self.maximumDrawnFileSize && sha256.count == 64
                }
                .sorted { $0.order < $1.order }
                .prefix(self.maximumModels))
            let layout = Array((response.layout ?? []).filter { $0.id == PatchgramRedoLayoutEntry.builtinId || self.isValidId($0.id) }.prefix(self.maximumLayoutEntries))
            let missing = models.filter { self.localPath(for: $0) == nil }
            self.downloadNext(missing, index: 0, headers: headers, completion: {
                let changed = self.publish(accountId: accountId, models: models, persist: persist)
                let layoutChanged = self.publishLayout(accountId: accountId, layout: layout, persist: persist)
                finish(changed || layoutChanged)
            })
        })
    }

    private static func downloadNext(_ models: [PatchgramRedoGrantedModel], index: Int, headers: [String: String]?, completion: @escaping () -> Void) {
        guard index < models.count else {
            completion()
            return
        }
        let model = models[index]
        let expected: (url: String, size: Int, sha256: String)?
        if let scene = model.scene {
            expected = (scene.url, scene.size, scene.sha256)
        } else if let url = model.url, let size = model.size, let sha256 = model.sha256 {
            expected = (url, size, sha256)
        } else {
            expected = nil
        }
        guard let expected, let url = URL(string: expected.url), url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              let target = self.fileURL(for: model) else {
            self.downloadNext(models, index: index + 1, headers: headers, completion: completion)
            return
        }
        // Sequential on purpose: small files, flat memory profile.
        let _ = (patchgramAPIData(url: url.absoluteString, headers: headers)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Data?, NoError> in
            return .single(nil)
        }
        |> take(1)
        |> deliverOn(self.fetchQueue)).start(next: { data in
            // Only a recipe this build can draw is kept; one from a newer format waits for an update.
            if let data, data.count == expected.size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected.sha256.lowercased(),
               model.scene == nil || PatchgramRedoScene.decode(data) != nil {
                let _ = try? data.write(to: target, options: [.atomic])
            }
            self.downloadNext(models, index: index + 1, headers: headers, completion: completion)
        })
    }

    private static func publish(accountId: Int64, models: [PatchgramRedoGrantedModel], persist: Bool) -> Bool {
        var changed = false
        let updated = self.state.modify { current in
            var current = current
            if current[accountId] != models {
                changed = true
                current[accountId] = models.isEmpty ? nil : models
            }
            return current
        }
        let persisted = self.persistedAccounts.modify { current in
            var current = current
            if persist {
                current.insert(accountId)
            }
            return current
        }
        if changed {
            if persist || persisted.contains(accountId) {
                let stored = updated.filter { persisted.contains($0.key) }
                if let data = try? JSONEncoder().encode(stored.mapKeys { String($0) }) {
                    UserDefaults.standard.set(data, forKey: self.defaultsKey)
                }
            }
            self.statePromise.set(updated)
        }
        self.removeUnreferencedFiles(keeping: updated)
        return changed
    }

    @discardableResult
    private static func publishLayout(accountId: Int64, layout: [PatchgramRedoLayoutEntry], persist: Bool) -> Bool {
        var changed = false
        let updated = self.layouts.modify { current in
            var current = current
            if (current[accountId] ?? []) != layout {
                changed = true
                current[accountId] = layout.isEmpty ? nil : layout
            }
            return current
        }
        if changed {
            let persisted = self.persistedAccounts.with { $0 }
            if persist || persisted.contains(accountId) {
                let stored = updated.filter { persisted.contains($0.key) || ($0.key == accountId && persist) }
                if let data = try? JSONEncoder().encode(stored.mapKeys { String($0) }) {
                    UserDefaults.standard.set(data, forKey: self.layoutDefaultsKey)
                }
            }
            self.layoutsPromise.set(updated)
        }
        return changed
    }

    private static func loadPersistedLayouts() -> [Int64: [PatchgramRedoLayoutEntry]] {
        guard let data = UserDefaults.standard.data(forKey: layoutDefaultsKey),
              let decoded = try? JSONDecoder().decode([String: [PatchgramRedoLayoutEntry]].self, from: data) else {
            return [:]
        }
        var result: [Int64: [PatchgramRedoLayoutEntry]] = [:]
        for (key, value) in decoded {
            if let id = Int64(key) {
                result[id] = value
            }
        }
        return result
    }

    private static func loadPersisted() -> [Int64: [PatchgramRedoGrantedModel]] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: [PatchgramRedoGrantedModel]].self, from: data) else {
            return [:]
        }
        var result: [Int64: [PatchgramRedoGrantedModel]] = [:]
        for (key, value) in decoded {
            if let id = Int64(key) {
                result[id] = value.filter { isValidId($0.id) && ($0.scene?.sha256 ?? $0.sha256)?.count == 64 }
            }
        }
        return result
    }

    private static func isValidId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64, let first = id.unicodeScalars.first, CharacterSet.lowercaseLetters.union(.decimalDigits).contains(first) else {
            return false
        }
        return id.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" }
    }

    private static func directory() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = base.appendingPathComponent("patchgram-redo-models", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        return directory
    }

    /// The file a model is shown from: its recipe, or the .tgs of a drawn-only model. Named by
    /// content, so a model the server re-publishes is downloaded again and two accounts granted the
    /// same model share one file.
    private static func fileURL(for model: PatchgramRedoGrantedModel) -> URL? {
        let sha256 = model.scene?.sha256 ?? model.sha256
        guard self.isValidId(model.id), let sha256, sha256.count == 64, sha256.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        let fileExtension = model.scene != nil ? "json" : "tgs"
        return self.directory()?.appendingPathComponent("\(model.id)-\(sha256.lowercased().prefix(16)).\(fileExtension)")
    }

    private static func removeUnreferencedFiles(keeping state: [Int64: [PatchgramRedoGrantedModel]]) {
        guard let directory = self.directory() else {
            return
        }
        let referenced = Set(state.values.flatMap { $0 }.compactMap { self.fileURL(for: $0)?.lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where !referenced.contains(file.lastPathComponent) {
            // Another account's refresh may have just downloaded this file and not published
            // its list yet.
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) > 10.0 * 60.0 {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

private extension Dictionary {
    func mapKeys<T: Hashable>(_ transform: (Key) -> T) -> [T: Value] {
        var result: [T: Value] = [:]
        for (key, value) in self {
            result[transform(key)] = value
        }
        return result
    }
}
