import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import PatchgramLegacyUI

// The GRAM price a collectible username or number was bought for, for the "Collectible Prices"
// profile tags (Patchgram → Accounts → NFT Info).
//
// A peer's usernames do not say which of them are collectibles, so every username in a profile is
// asked about once through `fragment.getCollectibleInfo`; one that is not a collectible simply has
// no price. Numbers are collectibles only on +888, so only those are asked about. A purchase never
// changes its price, so a price is kept for the lifetime of the process. The API cannot tell "not a
// collectible" from a failed request, so a missing answer is only remembered for a few minutes: the
// profile updates its data many times while open, and each update must not ask again.
//
// In USD ("Collectible Prices - Currency") the price is the dollar value Fragment reports for the
// purchase, or, with "Prices at Purchase Date" on, the GRAM amount at the TON/USD rate of the purchase
// date. That rate is a second request; until it answers the price stays hidden rather than flashing
// the other value, and only if it fails does the Fragment value stand in, as on the collectible's own
// info sheet.
//
// Main thread only: requests are made from the profile node and answered on the main queue.
public final class PatchgramCollectiblePriceStore {
    public static let shared = PatchgramCollectiblePriceStore()

    public enum Subject: Hashable {
        case username(String)
        case phoneNumber(String)

        // Usernames are case-insensitive; numbers are compared by their digits.
        fileprivate var normalized: Subject {
            switch self {
            case let .username(username):
                return .username(username.lowercased())
            case let .phoneNumber(phoneNumber):
                return .phoneNumber(phoneNumber.filter { $0.isNumber })
            }
        }

        public static func isCollectiblePhoneNumber(_ phoneNumber: String) -> Bool {
            return phoneNumber.filter({ $0.isNumber }).hasPrefix("888")
        }
    }

    private struct Key: Hashable {
        let accountPeerId: EnginePeer.Id
        let subject: Subject
    }

    public struct Price {
        // nanoGRAM.
        public let nano: Int64
        public let currency: String
        // In the currency's minor units (cents for USD).
        public let currencyAmount: Int64
        public let purchaseDate: Int32
    }

    public enum Amount {
        case gram(nano: Int64)
        case usd(cents: Int64)
    }

    // The purchase, or nil once the item turned out not to be a collectible.
    private var cache: [Key: Price?] = [:]
    // The purchase-date USD value, in cents; nil once the rate request failed.
    private var historicalCents: [Key: Int64?] = [:]
    private var pendingHistorical: [Key: PatchgramCollectiblePurchasePrice.Request] = [:]
    // When a rate request failed; it is asked again after the same interval as a missing item.
    private var historicalFailedAt: [Key: Double] = [:]
    private var pending: Set<Key> = []
    private var missing: [Key: Double] = [:]
    private let missingRetryInterval: Double = 10.0 * 60.0

    private let updatedPipe = ValuePipe<Void>()
    public var updated: Signal<Void, NoError> {
        return self.updatedPipe.signal()
    }

    // The amount to show in the currency the settings ask for, once known.
    public func cachedAmount(accountPeerId: EnginePeer.Id, subject: Subject) -> Amount? {
        let key = Key(accountPeerId: accountPeerId, subject: subject.normalized)
        guard let cached = self.cache[key], let price = cached else {
            return nil
        }
        if !PatchgramRuntime.nftCollectiblePricesInUSD {
            return .gram(nano: price.nano)
        }
        if PatchgramRuntime.nftPurchaseDatePrices {
            if let historical = self.historicalCents[key] {
                if let cents = historical {
                    return .usd(cents: cents)
                }
            } else {
                // Still asking for the purchase-date rate.
                return nil
            }
        }
        if price.currency == "USD", price.currencyAmount > 0 {
            return .usd(cents: price.currencyAmount)
        }
        return nil
    }

    public func request(context: AccountContext, subject: Subject) {
        let key = Key(accountPeerId: context.account.peerId, subject: subject.normalized)
        if let cached = self.cache[key] {
            if let price = cached {
                self.requestHistoricalIfNeeded(key: key, price: price)
            }
            return
        }
        if self.pending.contains(key) {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        if let missingAt = self.missing[key], now - missingAt < self.missingRetryInterval {
            return
        }
        self.pending.insert(key)

        let signal: Signal<TelegramCollectibleItemInfo?, NoError>
        switch subject {
        case let .username(username):
            signal = context.engine.peers.getCollectibleUsernameInfo(username: username)
        case let .phoneNumber(phoneNumber):
            signal = context.engine.peers.getCollectiblePhoneNumberInfo(phoneNumber: phoneNumber)
        }
        let _ = (signal
        |> deliverOnMainQueue).startStandalone(next: { [weak self] info in
            guard let self else {
                return
            }
            self.pending.remove(key)
            guard let info else {
                self.missing[key] = CFAbsoluteTimeGetCurrent()
                return
            }
            if info.cryptoCurrency == "TON", info.cryptoCurrencyAmount > 0 {
                let price = Price(nano: info.cryptoCurrencyAmount, currency: info.currency, currencyAmount: info.currencyAmount, purchaseDate: info.purchaseDate)
                self.cache[key] = .some(price)
                self.requestHistoricalIfNeeded(key: key, price: price)
                self.updatedPipe.putNext(Void())
            } else {
                self.cache[key] = .some(nil)
            }
        })
    }

    private func requestHistoricalIfNeeded(key: Key, price: Price) {
        guard PatchgramRuntime.nftCollectiblePricesInUSD, PatchgramRuntime.nftPurchaseDatePrices else {
            return
        }
        if self.pendingHistorical[key] != nil {
            return
        }
        if let historical = self.historicalCents[key] {
            guard historical == nil, let failedAt = self.historicalFailedAt[key], CFAbsoluteTimeGetCurrent() - failedAt >= self.missingRetryInterval else {
                return
            }
        }
        let request = PatchgramCollectiblePurchasePrice.request(timestamp: price.purchaseDate, completion: { [weak self] rate in
            guard let self else {
                return
            }
            self.pendingHistorical.removeValue(forKey: key)
            let cents = rate.flatMap { PatchgramCollectiblePurchasePrice.cents(nano: price.nano, price: $0) }
            self.historicalCents[key] = .some(cents)
            if cents == nil {
                self.historicalFailedAt[key] = CFAbsoluteTimeGetCurrent()
            } else {
                self.historicalFailedAt.removeValue(forKey: key)
            }
            self.updatedPipe.putNext(Void())
        })
        if let request {
            self.pendingHistorical[key] = request
        } else {
            // No usable purchase date: fall back to the Fragment value straight away.
            self.historicalCents[key] = .some(nil)
        }
    }
}
