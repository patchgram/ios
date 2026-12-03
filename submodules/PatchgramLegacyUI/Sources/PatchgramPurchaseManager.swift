import Foundation
import StoreKit
import SwiftSignalKit

// Patchgram: the App Store side of Premium.
//
// It exists so the Premium screen never imports StoreKit and `PatchgramPremiumManager` stays about
// entitlement, which arrives from our own server over a signed channel and has nothing to do with
// the store. Nothing here decides whether anybody has Premium — a purchase is a receipt, and the
// backend is the only thing that turns one into a subscription.
//
// The price is deliberately not a constant anywhere in the client. `Product.displayPrice` is the
// App Store's own localised string for the account's storefront, so currency, formatting and
// regional pricing are the store's answer rather than one we would have to keep in step with it.
//
// A bought transaction is never finished until the backend has granted the term it paid for.
// That is the whole safety net: StoreKit keeps an unfinished transaction across relaunches,
// reinstalls and devices and re-offers it through `Transaction.unfinished`, so a purchase that was
// interrupted — network died, app killed, buyer never confirmed in the bot — comes back on the next
// launch instead of becoming money paid for nothing.
public final class PatchgramPurchaseManager {
    public static let shared = PatchgramPurchaseManager()

    public static var isTestFlightBuild: Bool {
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    }

    /// The subscription product. Nothing resolves until this identifier exists in App Store Connect;
    /// until then `offer` stays nil and the button says so by being disabled.
    public static let productIdentifier = "com.patchgram.premium.monthly"

    private static let appAccountTokenDefaultsKey = "patchgram.premium.appAccountToken"
    private static let settledTransactionsDefaultsKey = "patchgram.premium.settledTransactions"
    /// One entry per purchase this install has settled. Small by construction — a subscription is
    /// bought once a month at most — and capped so a long-lived install cannot grow it without end.
    private static let settledTransactionsLimit = 32

    public struct Offer: Equatable {
        public let identifier: String
        /// Already localised by StoreKit — render it, do not parse it.
        public let displayPrice: String
    }

    /// A paid-for transaction the backend has not settled yet.
    public struct PendingPurchase: Equatable {
        public let transactionId: UInt64
        /// Apple's signed transaction, exactly as it will be sent for redemption.
        public let signedTransaction: String
    }

    public enum PurchaseOutcome {
        /// Paid. The transaction is deliberately still unfinished.
        case purchased(PendingPurchase)
        case cancelled
        /// Waiting on someone else — parental approval, or a payment method that needs action.
        case deferred
        case failed
    }

    private let offerValue = ValuePromise<Offer?>(nil, ignoreRepeated: true)
    private let pendingValue = ValuePromise<PendingPurchase?>(nil, ignoreRepeated: true)
    // Every field below is read and written only on the main queue. A lock would be the obvious
    // guard and is the wrong one here: `NSLock.lock()` is unavailable inside an async context, so a
    // fetch's completion could not take it. Confining the state to one queue costs nothing and says
    // the same thing. This is a singleton, so `[weak self]` would never break a cycle either way.
    private var isLoading = false
    private var hasResolved = false
    private var product: Product?
    private var pendingPurchase: PendingPurchase?
    private var updatesTask: Task<Void, Never>?
    // A scan started before a purchase completed must not report "nothing pending" over the
    // transaction that purchase just produced. Every write bumps the counter; a scan that finishes
    // against a stale one is dropped.
    private var pendingGeneration = 0

    private init() {
    }

    public var offer: Signal<Offer?, NoError> {
        return self.offerValue.get()
    }

    /// The transaction still waiting to be settled, if any. Drives the screen's "finish activation"
    /// state, so a buyer who dropped out mid-flow is shown the way back in rather than a button
    /// offering to sell them the same month twice.
    public var pending: Signal<PendingPurchase?, NoError> {
        return self.pendingValue.get()
    }

    public var currentPending: PendingPurchase? {
        return self.pendingPurchase
    }

    /// Starts watching for transactions Apple delivers outside a purchase we initiated: an approved
    /// Ask to Buy, a purchase made on another device, a refund. Call once at launch — before any
    /// screen exists, because an unfinished transaction has to be noticed whether or not anybody
    /// opens the Premium screen.
    public func start() {
        Queue.mainQueue().async {
            guard self.updatesTask == nil else { return }
            self.updatesTask = Task.detached {
                for await _ in Transaction.updates {
                    PatchgramPurchaseManager.shared.refreshPending()
                }
            }
            self.refreshPending()
        }
    }

    /// Safe to call on every appearance of the screen: it resolves once and then does nothing.
    ///
    /// A failed lookup does not count as resolved, so a screen opened again after the store was
    /// unreachable tries once more — otherwise a single bad moment would leave the button grey for
    /// the rest of the process's life.
    public func load() {
        Queue.mainQueue().async {
            if self.isLoading || self.hasResolved {
                return
            }
            self.isLoading = true
            Task {
                // The error is reported rather than swallowed: an empty result and a thrown lookup
                // are the same grey button on screen but completely different problems — one means
                // the product is not sellable yet (agreement, availability, propagation), the other
                // means the request never reached the store. Silently discarding it left no way to
                // tell them apart from outside.
                var products: [Product] = []
                do {
                    products = try await Product.products(for: [PatchgramPurchaseManager.productIdentifier])
                    if products.isEmpty {
                        print("[Patchgram] StoreKit returned no product for \(PatchgramPurchaseManager.productIdentifier)")
                    }
                } catch {
                    print("[Patchgram] StoreKit lookup failed for \(PatchgramPurchaseManager.productIdentifier): \(error)")
                }
                let product = products.first
                Queue.mainQueue().async {
                    if let product {
                        self.product = product
                        self.offerValue.set(Offer(identifier: product.id, displayPrice: product.displayPrice))
                    }
                    // No product configured yet, or the store is unreachable: the offer stays nil and
                    // the caller shows a disabled button rather than a live one that fails on tap.
                    self.isLoading = false
                    self.hasResolved = product != nil
                }
            }
        }
    }

    /// Re-reads what StoreKit is still holding for us. Cheap, and the only way to learn about a
    /// transaction this process did not itself create.
    public func refreshPending() {
        Queue.mainQueue().async {
            self.pendingGeneration += 1
            let generation = self.pendingGeneration
            let settled = self.settledTransactionIds()
            Task.detached {
                let found = await PatchgramPurchaseManager.firstUnfinished()
                Queue.mainQueue().async {
                    guard generation == self.pendingGeneration else { return }
                    if let found, settled.contains(found.transactionId) {
                        // Settled with the backend, but StoreKit is still holding it: the finish
                        // did not take, or the process died between the two. Retry the finish and
                        // keep it off the screen — asking the buyer to settle a purchase that is
                        // already settled is the one thing that cannot help them.
                        self.setPending(nil)
                        let transactionId = found.transactionId
                        Task.detached {
                            await PatchgramPurchaseManager.finishStoreKitTransaction(transactionId: transactionId)
                        }
                        return
                    }
                    self.setPending(found)
                }
            }
        }
    }

    public func purchase(completion: @escaping (PurchaseOutcome) -> Void) {
        Queue.mainQueue().async {
            guard let product = self.product else {
                completion(.failed)
                return
            }
            let token = self.appAccountToken()
            Task {
                let outcome = await PatchgramPurchaseManager.buy(product: product, appAccountToken: token)
                Queue.mainQueue().async {
                    if case let .purchased(purchase) = outcome {
                        self.setPending(purchase)
                    }
                    completion(outcome)
                }
            }
        }
    }

    /// Apple's restore path. A non-renewing subscription stays in `currentEntitlements` — Apple
    /// documents it as "the latest transaction for each non-renewing subscription, including
    /// finished ones", and a refunded one drops out — so re-reading it recovers a purchase made on
    /// another device or before a reinstall.
    ///
    /// This is only half of restoring, and the smaller half: the subscription itself lives on the
    /// backend against a Telegram account, so a buyer whose term is still running gets it back by
    /// activating the device, with or without a transaction to replay.
    public func restore(completion: @escaping (PendingPurchase?) -> Void) {
        Task {
            try? await AppStore.sync()
            let recovered = await PatchgramPurchaseManager.latestEntitlement()
            Queue.mainQueue().async {
                // A transaction this install has already settled is not something to replay.
                // `currentEntitlements` keeps answering with a non-renewing subscription for good,
                // finished or not, which is exactly what makes it useful on a device that has never
                // seen the purchase — and exactly what made Restore, on the device that bought it,
                // re-arm "finish activation" over the Activate button the buyer actually needed. On
                // that device there is nothing left to redeem: the term is on the account, and the
                // way back is to bind this device to it.
                if let recovered, !self.settledTransactionIds().contains(recovered.transactionId) {
                    self.setPending(recovered)
                    completion(recovered)
                    return
                }
                completion(self.pendingPurchase)
            }
        }
    }

    /// Called once the backend has settled the transaction — granted it, or refused it for good.
    /// Until then the transaction stays unfinished on purpose.
    public func finish(transactionId: UInt64) {
        Queue.mainQueue().async {
            self.markSettled(transactionId: transactionId)
            if self.pendingPurchase?.transactionId == transactionId {
                self.setPending(nil)
            }
            Task.detached {
                await PatchgramPurchaseManager.finishStoreKitTransaction(transactionId: transactionId)
                PatchgramPurchaseManager.shared.refreshPending()
            }
        }
    }

    // MARK: - Internals

    /// Stable for the life of the install. It travels with the purchase into Apple's records and
    /// comes back on every notification about it, which is what lets a purchase nobody ever
    /// confirmed still be traced to the device that made it.
    private func appAccountToken() -> UUID {
        if let stored = UserDefaults.standard.string(forKey: Self.appAccountTokenDefaultsKey),
           let token = UUID(uuidString: stored) {
            return token
        }
        let token = UUID()
        UserDefaults.standard.set(token.uuidString, forKey: Self.appAccountTokenDefaultsKey)
        return token
    }

    /// Transactions the backend has already settled — granted, or refused for good.
    ///
    /// Kept because StoreKit cannot answer the question. A non-renewing subscription stays in
    /// `currentEntitlements` for the life of the Apple ID whether or not it was ever finished, so
    /// "has this receipt been redeemed?" is ours to remember; forgetting it is what let a purchase
    /// settled weeks ago keep presenting itself as unsettled work.
    private func settledTransactionIds() -> [UInt64] {
        let stored = UserDefaults.standard.array(forKey: Self.settledTransactionsDefaultsKey) as? [NSNumber]
        return stored?.map { $0.uint64Value } ?? []
    }

    private func markSettled(transactionId: UInt64) {
        var ids = self.settledTransactionIds()
        guard !ids.contains(transactionId) else { return }
        ids.append(transactionId)
        let trimmed = ids.suffix(Self.settledTransactionsLimit).map { NSNumber(value: $0) }
        UserDefaults.standard.set(trimmed, forKey: Self.settledTransactionsDefaultsKey)
    }

    private static func finishStoreKitTransaction(transactionId: UInt64) async {
        for await result in Transaction.unfinished {
            guard case let .verified(transaction) = result, transaction.id == transactionId else { continue }
            await transaction.finish()
        }
    }

    private func setPending(_ purchase: PendingPurchase?) {
        self.pendingGeneration += 1
        self.pendingPurchase = purchase
        self.pendingValue.set(purchase)
    }

    private static func buy(product: Product, appAccountToken: UUID) async -> PurchaseOutcome {
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase(options: [.appAccountToken(appAccountToken)])
        } catch {
            return .failed
        }
        switch result {
        case let .success(verification):
            // Deliberately taking the payload whether or not StoreKit could verify it locally: the
            // backend checks Apple's signature itself against a pinned root, so an unverified blob
            // is refused there rather than trusted here.
            guard case let .verified(transaction) = verification else {
                return .failed
            }
            return .purchased(PendingPurchase(
                transactionId: transaction.id,
                signedTransaction: verification.jwsRepresentation
            ))
        case .userCancelled:
            return .cancelled
        case .pending:
            return .deferred
        @unknown default:
            return .failed
        }
    }

    private static func firstUnfinished() async -> PendingPurchase? {
        for await result in Transaction.unfinished {
            guard case let .verified(transaction) = result,
                  transaction.productID == PatchgramPurchaseManager.productIdentifier else { continue }
            return PendingPurchase(transactionId: transaction.id, signedTransaction: result.jwsRepresentation)
        }
        return nil
    }

    private static func latestEntitlement() async -> PendingPurchase? {
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result,
                  transaction.productID == PatchgramPurchaseManager.productIdentifier,
                  transaction.revocationDate == nil else { continue }
            return PendingPurchase(transactionId: transaction.id, signedTransaction: result.jwsRepresentation)
        }
        return nil
    }
}
