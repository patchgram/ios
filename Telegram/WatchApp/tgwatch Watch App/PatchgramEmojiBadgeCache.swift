import Foundation
import Observation
import OSLog
import TDShim

/// Resolves a badge's custom-emoji file id to sticker artwork on disk, through TDLib.
///
/// The badge snapshot names artwork by Telegram custom-emoji id; only a logged-in TDLib client
/// can turn that into pixels (`getCustomEmojiStickers` → `downloadFile`). The active `TDClient`
/// adopts this cache when its chat list appears, and every `PatchgramBadgeMark` that needs
/// artwork asks here. Results are keyed by emoji id and kept for the process lifetime — badge
/// artwork is a handful of tiny files, and the ids change only when the backend snapshot does.
///
/// Emoji stickers are downloaded with `synchronous: true`: the files are a few KB, and skipping
/// the `updateFile` plumbing keeps this store free of any coupling to the history stores.
@Observable
@MainActor
final class PatchgramEmojiBadgeCache {
    static let shared = PatchgramEmojiBadgeCache()

    struct ResolvedEmoji: Equatable {
        let localPath: String
        let format: StickerFormatKind
    }

    private(set) var resolved: [Int64: ResolvedEmoji] = [:]

    /// Ids that resolved to nothing (unknown emoji, undownloadable file). Remembered so a badge
    /// that cannot render does not re-ask TDLib on every row repaint.
    private var failed: Set<Int64> = []
    private var inFlight: Set<Int64> = []
    private weak var client: TDClient?
    private let logger = Logger(subsystem: "com.isaac.tgwatch", category: "patchgram-badges")

    /// Called by the active account's chat list. Adopting a different client (account switch)
    /// keeps the resolved artwork — the files belong to the previous account's TDLib directory,
    /// but they are already on disk and emoji ids are global, so reuse is safe until the old
    /// account directory is deleted; a failed decode simply falls back to the built-in mark.
    func adopt(client: TDClient) {
        if self.client !== client {
            self.client = client
            // What failed under the old client may succeed under the new one.
            self.failed.removeAll()
        }
    }

    func resolve(_ emojiId: Int64) {
        guard self.resolved[emojiId] == nil, !self.failed.contains(emojiId), !self.inFlight.contains(emojiId) else {
            return
        }
        guard let client = self.client else { return }
        self.inFlight.insert(emojiId)
        Task { [weak self] in
            let result = await client.fetchCustomEmojiSticker(emojiId: emojiId)
            guard let self else { return }
            self.inFlight.remove(emojiId)
            if let result {
                self.resolved[emojiId] = ResolvedEmoji(localPath: result.localPath, format: result.format)
            } else {
                self.failed.insert(emojiId)
                self.logger.warning("custom emoji badge \(emojiId, privacy: .public) did not resolve — using the built-in mark")
            }
        }
    }
}
