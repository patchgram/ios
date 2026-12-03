import Foundation
import AccountContext
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences

/// The account-local Customize Money selection shared by the profile card and receive QR sheet.
/// Uses the wallet's gift/status resolution; callers create this only for the account's own wallet.
public final class WalletMoneyAppearanceSource {
    public var updated: (() -> Void)?
    public private(set) var isLoaded = false
    public var balanceDecimalPlaces: Int? { self.appearance.balancePrecision.decimalPlaces }
    public var gift: StarGift.UniqueGift? {
        if let gift = self.appearance.resolvedGift(statusGiftId: self.statusGiftId, ownedGifts: self.ownedGifts) {
            return gift
        }
        return self.rememberedStatusGift
    }

    /// With the card following the emoji status, the status gift is found only once the whole gift inventory has loaded,
    /// which can take seconds. Until then the card would be the default one: the card flying out of the profile's
    /// balance started blue and turned into the custom card mid-flight. The last status gift found is remembered (per
    /// account, across launches) and stands in while its status is still the same; the inventory replaces it.
    private var rememberedStatusGift: StarGift.UniqueGift? {
        guard self.appearance.enabled, self.appearance.syncWithGiftStatus, let statusGiftId = self.statusGiftId, !self.inventoryFinished else {
            return nil
        }
        guard let remembered = WalletMoneyAppearanceSource.rememberedStatusGift(accountId: self.context.account.id.int64), remembered.id == statusGiftId else {
            return nil
        }
        return remembered
    }

    private static var rememberedStatusGifts: [Int64: StarGift.UniqueGift] = [:]

    private static func rememberedStatusGiftKey(accountId: Int64) -> String {
        return "patchgram.moneyStatusGift.\(accountId)"
    }

    private static func rememberedStatusGift(accountId: Int64) -> StarGift.UniqueGift? {
        if let gift = self.rememberedStatusGifts[accountId] {
            return gift
        }
        guard let data = UserDefaults.standard.data(forKey: self.rememberedStatusGiftKey(accountId: accountId)), let gift = try? JSONDecoder().decode(StarGift.UniqueGift.self, from: data) else {
            return nil
        }
        self.rememberedStatusGifts[accountId] = gift
        return gift
    }

    private static func rememberStatusGift(_ gift: StarGift.UniqueGift, accountId: Int64) {
        if self.rememberedStatusGifts[accountId] == gift {
            return
        }
        self.rememberedStatusGifts[accountId] = gift
        if let data = try? JSONEncoder().encode(gift) {
            UserDefaults.standard.set(data, forKey: self.rememberedStatusGiftKey(accountId: accountId))
        }
    }

    private let context: AccountContext
    private let disposables = DisposableSet()
    private var inventory: ProfileGiftsContext?
    private var appearance = PatchgramMoneyAppearance()
    private var ownedGifts: [StarGift.UniqueGift] = []
    private var inventoryIds: Set<Int64>?
    private var inventoryFinished = false
    private var settingsLoaded = false
    private var peerLoaded = false
    private var statusGiftId: Int64?
    private var requestedStatusGiftId: Int64?
    private var expirationTimer: SwiftSignalKit.Timer?

    public init(context: AccountContext) {
        self.context = context
        self.disposables.add((patchgramSettingsSignal(accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            let settings = data
            let appearance = settings.moneyAppearanceByAccount[String(context.account.id.int64)] ?? PatchgramMoneyAppearance()
            let previousGiftId = self.appearance.gift?.id
            if appearance.syncWithGiftStatus && (!self.appearance.syncWithGiftStatus || !self.appearance.enabled) { self.requestedStatusGiftId = nil }
            self.appearance = appearance
            self.settingsLoaded = true
            self.ensureInventoryIfNeeded()
            if appearance.gift?.id != previousGiftId, appearance.gift != nil, self.inventoryIds != nil {
                self.inventoryIds = nil
                self.inventory?.reload()
            } else {
                self.validateGift()
            }
            self.refreshStatusGiftIfNeeded()
            self.notify()
        }))
        self.disposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            let statusGiftId = WalletGiftStatus.giftId(status: peer?.emojiStatus)
            if self.statusGiftId != statusGiftId { self.requestedStatusGiftId = nil }
            self.statusGiftId = statusGiftId
            self.peerLoaded = true
            self.expirationTimer?.invalidate()
            if statusGiftId != nil, let expiration = peer?.emojiStatus?.expirationDate {
                let timer = SwiftSignalKit.Timer(timeout: max(0.1, Double(expiration) - Date().timeIntervalSince1970 + 0.1), repeat: false, completion: { [weak self] in
                    guard let self else { return }
                    self.statusGiftId = nil
                    self.notify()
                }, queue: .mainQueue())
                self.expirationTimer = timer
                timer.start()
            }
            self.refreshStatusGiftIfNeeded()
            self.notify()
        }))
    }

    private func ensureInventoryIfNeeded() {
        guard self.inventory == nil, self.appearance.enabled,
              self.appearance.gift != nil || self.appearance.syncWithGiftStatus else { return }
        let context = self.context
        let inventory = ProfileGiftsContext(account: context.account, peerId: context.account.peerId, collectionId: nil, filter: .All, limit: 100)
        self.inventory = inventory
        self.disposables.add((inventory.state |> deliverOnMainQueue).start(next: { [weak self] inventory in
            guard let self else { return }
            self.ownedGifts = inventory.gifts.compactMap { if case let .unique(gift) = $0.gift { return gift }; return nil }
            if case .ready(canLoadMore: false, nextOffset: _) = inventory.dataState { self.inventoryFinished = true }
            if inventory.inventoryLoadSucceeded {
                self.inventoryIds = Set(self.ownedGifts.map { $0.id })
                self.validateGift()
                self.refreshStatusGiftIfNeeded()
            }
            self.notify()
        }))
        inventory.loadAll()
    }

    private func validateGift() {
        guard let ids = self.inventoryIds, let gift = self.appearance.gift, !ids.contains(gift.id) else { return }
        // Match the wallet's sold-gift fallback, preserving precision and other independent settings.
        // The main wallet owns persistence of inventory validation; this surface only resolves it.
        self.appearance = self.appearance.clearingGift()
    }

    private func refreshStatusGiftIfNeeded() {
        guard self.appearance.enabled, self.appearance.syncWithGiftStatus, let id = self.statusGiftId,
              self.inventoryIds != nil, !self.ownedGifts.contains(where: { $0.id == id }), self.requestedStatusGiftId != id else { return }
        self.requestedStatusGiftId = id
        self.inventoryIds = nil
        self.inventoryFinished = false
        self.inventory?.reload()
    }

    private func notify() {
        if self.appearance.enabled, self.appearance.syncWithGiftStatus, let statusGiftId = self.statusGiftId, let gift = self.appearance.resolvedGift(statusGiftId: statusGiftId, ownedGifts: self.ownedGifts) {
            WalletMoneyAppearanceSource.rememberStatusGift(gift, accountId: self.context.account.id.int64)
        }
        self.isLoaded = self.settingsLoaded && (!self.appearance.enabled || !self.appearance.syncWithGiftStatus || (self.peerLoaded && (self.statusGiftId == nil || self.gift != nil || self.inventoryFinished)))
        self.updated?()
    }

    deinit {
        self.disposables.dispose()
        self.expirationTimer?.invalidate()
    }
}
