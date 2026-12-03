import Foundation
import TelegramCore

/// Presentation-only concept. Never insert this item into a payments context or cache.
public enum PatchgramRedoConcept {
    public static let id: Int64 = -0x5245444f
    public static let slug = "patchgram-concept-redo-1"
    public static let stableId = "patchgram_concept_redo"
    /// Granted drawn models are their own concept gifts, one per model.
    private static let modelSlugPrefix = "patchgram-concept-redo-model-"

    public static func isGift(_ gift: StarGift.UniqueGift) -> Bool {
        if gift.id == self.id && gift.slug == self.slug {
            return true
        }
        return gift.id < 0 && gift.slug.hasPrefix(self.modelSlugPrefix)
    }

    public static func isGift(_ gift: StarGift) -> Bool {
        if case let .unique(gift) = gift {
            return self.isGift(gift)
        }
        return false
    }

    /// Unique per concept gift, for list identity.
    public static func stableId(_ gift: StarGift) -> String {
        if case let .unique(gift) = gift, gift.slug.hasPrefix(self.modelSlugPrefix) {
            return self.stableId + "_" + String(gift.slug.dropFirst(self.modelSlugPrefix.count))
        }
        return self.stableId
    }

    /// The id a profile layout knows a concept gift by: the granted model's id, or the built-in one's.
    public static func layoutId(_ gift: StarGift) -> String {
        if case let .unique(gift) = gift, gift.slug.hasPrefix(self.modelSlugPrefix) {
            return String(gift.slug.dropFirst(self.modelSlugPrefix.count))
        }
        return PatchgramRedoLayoutEntry.builtinId
    }

    /// Whether a concept gift is a drawn-only granted model, shown from its .tgs like any other
    /// gift instead of in 3D.
    public static func isDrawn(_ gift: StarGift.UniqueGift) -> Bool {
        guard self.isGift(gift), gift.slug.hasPrefix(self.modelSlugPrefix) else {
            return false
        }
        for attribute in gift.attributes {
            if case let .model(_, file, _, _) = attribute {
                return file.fileName?.hasPrefix(self.drawnFilePrefix) == true
            }
        }
        return false
    }

    /// What a concept gift's 3D view shows: the built-in Redo, or a granted model's recipe.
    public static func modelSource(_ gift: StarGift) -> PatchgramRedoModelSource {
        guard case let .unique(gift) = gift, gift.slug.hasPrefix(self.modelSlugPrefix) else {
            return .builtin
        }
        let modelId = String(gift.slug.dropFirst(self.modelSlugPrefix.count))
        guard let path = PatchgramRedoModelStore.localPath(modelId: modelId) else {
            return .builtin
        }
        return .recipe(id: modelId, path: path)
    }

    /// The usernames a concept gift's header credits as "released by". The built-in Redo credits
    /// its authors; a granted model credits whoever the grant names in the admin panel, or no one.
    public static func releasedBy(_ gift: StarGift) -> [String] {
        guard case let .unique(gift) = gift, self.isGift(gift) else {
            return []
        }
        guard gift.slug.hasPrefix(self.modelSlugPrefix) else {
            return ["IdeaAnimator", "madrik1337"]
        }
        guard case let .peerId(ownerId)? = gift.owner,
              let model = PatchgramRedoModelStore.model(accountId: ownerId.id._internalGetInt64Value(), modelId: String(gift.slug.dropFirst(self.modelSlugPrefix.count))) else {
            return []
        }
        return (model.gift?.releasedBy ?? []).filter { name in
            !name.isEmpty && name.count <= 32 && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" } && name.unicodeScalars.allSatisfy { $0.isASCII }
        }
    }

    public static func shouldDisplay(enabled: Bool, allowsLocalConcepts: Bool, isSelf: Bool, isSelecting: Bool, isReordering: Bool, isCollection: Bool, filter: ProfileGiftsContext.Filters) -> Bool {
        return enabled && allowsLocalConcepts && isSelf && !isSelecting && !isReordering && !isCollection && filter == .All
    }

    /// The gifts an administrator granted to `ownerPeerId`, in catalog order, as the profile shows
    /// them to its owner (`viewerIsOwner`) or to anyone else: an owner-only grant shows only to
    /// its owner.
    public static func makeGrantedGifts(ownerPeerId: EnginePeer.Id, viewerIsOwner: Bool, languageCode: String) -> [ProfileGiftsContext.State.StarGift] {
        return PatchgramRedoModelStore.availableModels(accountId: ownerPeerId.id._internalGetInt64Value())
            .filter { $0.isVisible(viewerIsOwner: viewerIsOwner) }
            .compactMap { self.makeGift(ownerPeerId: ownerPeerId, model: $0, languageCode: languageCode) }
    }

    public static func makeGift(ownerPeerId: EnginePeer.Id) -> ProfileGiftsContext.State.StarGift? {
        PatchgramRedo3DView.preload()
        guard let patternFile = self.patternFile() else {
            return nil
        }
        return self.wrap(StarGift.UniqueGift(
            id: self.id, giftId: self.id, title: "Redo", number: 1, slug: self.slug,
            owner: .peerId(ownerPeerId),
            attributes: [
                .model(name: "3D", file: patternFile, rarity: .permille(1), crafted: false),
                .pattern(name: "Gamepad", file: patternFile, rarity: .permille(1)),
                .backdrop(name: "Black", id: 0, innerColor: 0x363738, outerColor: 0x0e0f0f, patternColor: 0x6c6868, textColor: 0x8c8f91, rarity: .permille(1))
            ],
            availability: .init(issued: 1, total: 1), giftAddress: nil, resellAmounts: nil,
            resellForTonOnly: false, releasedBy: nil, valueAmount: 153600, valueCurrency: "USD",
            valueUsdAmount: 153600, flags: [], themePeerId: nil, peerColor: nil,
            hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        ), number: 1)
    }

    private static let drawnFilePrefix = "patchgram-redo-drawn-"

    /// The .tgs of a drawn-only model as a sticker file, read straight from disk like the pattern.
    private static func drawnFile(model: PatchgramRedoGrantedModel, path: String) -> TelegramMediaFile {
        // Keyed by content, so a re-published drawing is not served from the old one's cache.
        let fileId = 0x4000000000000000 | self.stableNumber(model.id + (model.sha256 ?? ""))
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: 0, id: fileId),
            partialReference: nil,
            resource: LocalFileReferenceMediaResource(localFilePath: path, randomId: fileId),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "application/x-tgsticker", size: model.size.map { Int64($0) },
            attributes: [.FileName(fileName: self.drawnFilePrefix + model.id + ".tgs"), .Animated, .Sticker(displayText: "🎮", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: []
        )
    }

    private static func makeGift(ownerPeerId: EnginePeer.Id, model: PatchgramRedoGrantedModel, languageCode: String) -> ProfileGiftsContext.State.StarGift? {
        guard let path = PatchgramRedoModelStore.localPath(for: model), let patternFile = self.patternFile() else {
            return nil
        }
        let modelFile = model.scene == nil ? self.drawnFile(model: model, path: path) : patternFile
        // Number, price, availability and rarity are set per grant in the admin panel.
        let display = model.gift
        let number = display?.number ?? Int32(clamping: max(1, model.order))
        let rarity = max(1, min(1000, display?.rarityPermille ?? 1))
        let total = max(1, display?.total ?? 1)
        let issued = max(1, min(total, display?.issued ?? total))
        let value = display?.valueCents ?? 153600
        return self.wrap(StarGift.UniqueGift(
            id: self.id - Int64(1 + self.stableNumber(model.id) % 0x7fffff), giftId: self.id, title: "Redo", number: number, slug: self.modelSlugPrefix + model.id,
            owner: .peerId(ownerPeerId),
            attributes: [
                .model(name: model.localizedTitle(languageCode: languageCode), file: modelFile, rarity: .permille(rarity), crafted: false),
                .pattern(name: "Gamepad", file: patternFile, rarity: .permille(1)),
                .backdrop(name: "Black", id: 0, innerColor: 0x363738, outerColor: 0x0e0f0f, patternColor: 0x6c6868, textColor: 0x8c8f91, rarity: .permille(1))
            ],
            availability: .init(issued: issued, total: total), giftAddress: nil, resellAmounts: nil,
            resellForTonOnly: false, releasedBy: nil, valueAmount: value, valueCurrency: "USD",
            valueUsdAmount: value, flags: [], themePeerId: nil, peerColor: nil,
            hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
        ), number: number)
    }

    private static func patternFile() -> TelegramMediaFile? {
        let owningBundle = Bundle(for: PatchgramRedo3DView.self)
        guard let bundleURL = owningBundle.url(forResource: "PatchgramRedo3D", withExtension: "bundle"),
              let bundle = Bundle(url: bundleURL),
              let patternURL = bundle.url(forResource: "RedoGamepad", withExtension: "tgs") else {
            return nil
        }
        let patternId: Int64 = 5199672727786522651
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: 0, id: patternId),
            partialReference: nil,
            resource: LocalFileReferenceMediaResource(localFilePath: patternURL.path, randomId: patternId),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "application/x-tgsticker", size: nil,
            attributes: [.FileName(fileName: "RedoGamepad.tgs"), .Animated, .Sticker(displayText: "🎮", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: []
        )
    }

    /// A stable positive number for a model id (FNV-1a), used for the gift id.
    private static func stableNumber(_ value: String) -> Int64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int64(bitPattern: hash & 0x3fffffffffffffff)
    }

    private static func wrap(_ gift: StarGift.UniqueGift, number: Int32) -> ProfileGiftsContext.State.StarGift {
        return ProfileGiftsContext.State.StarGift(
            gift: .unique(gift), reference: nil, fromPeer: nil, date: 0, text: nil,
            entities: nil, nameHidden: false, savedToProfile: true, pinnedToTop: false,
            convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil,
            transferStars: nil, canTransferDate: nil, canResaleDate: nil, collectionIds: nil,
            prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil,
            number: number, isRefunded: false, canCraftAt: nil
        )
    }
}
