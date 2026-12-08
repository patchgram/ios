import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TextFormat
import TelegramUIPreferences
import PatchgramLegacyUI
import AccountContext
import LocalizedPeerData
import ItemListUI
import AlertUI
import PresentationDataUtils

// Patchgram: a feature row identified by a case rather than by its own title. The title used to be
// the key for both the row's sort position and its icon, which meant renaming the feature — exactly
// what this change does — silently moved the row and blanked its icon.
enum PatchgramPremiumFeature: Int32, CaseIterable {
    case extendedEssentials
    case accounts
    case calls
    case export
    case ads

    var title: String {
        switch self {
        case .extendedEssentials: return "Extended Essentials"
        case .accounts: return "Account management"
        case .calls: return "Calls & recordings"
        case .export: return "Chat export"
        case .ads: return "Ad controls"
        }
    }

    var subtitle: String {
        switch self {
        case .extendedEssentials: return "Send messages with delay, keep local drafts, and stay in control of your message history."
        case .accounts: return "Manage more accounts with a single Patchgram session."
        case .calls: return "Unlock call recording and voice customisation tools."
        case .export: return "Save important conversations for offline access."
        case .ads: return "Keep your chats focused and distraction-free."
        }
    }

    var symbolName: String {
        switch self {
        case .extendedEssentials: return "eye.fill"
        case .accounts: return "person.2.fill"
        case .calls: return "phone.fill"
        case .export: return "square.and.arrow.up.fill"
        case .ads: return "sparkles"
        }
    }
}

private enum PatchgramPremiumSection: Int32 {
    case info
    case about
    case actions
}

private enum PatchgramPremiumEntry: ItemListNodeEntry {
    case hero
    case featureHeader
    case feature(PatchgramPremiumFeature, Bool)
    case aboutHeader
    case about
    case legal
    case actionsHeader
    case restore
    case refresh
    case disconnect

    var section: ItemListSectionId {
        switch self {
        case .hero:
            return PatchgramPremiumSection.info.rawValue
        case .featureHeader, .feature:
            return PatchgramPremiumSection.info.rawValue
        case .aboutHeader, .about, .legal:
            return PatchgramPremiumSection.about.rawValue
        case .actionsHeader, .restore, .refresh, .disconnect:
            return PatchgramPremiumSection.actions.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .hero: return 0
        case .featureHeader: return 1
        case let .feature(feature, _): return 10 + feature.rawValue
        case .aboutHeader: return 20
        case .about: return 21
        case .legal: return 22
        case .actionsHeader: return 40
        case .restore: return 41
        case .refresh: return 42
        case .disconnect: return 43
        }
    }

    static func <(lhs: PatchgramPremiumEntry, rhs: PatchgramPremiumEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let actions = arguments as! PatchgramPremiumActions
        switch self {
        case .hero:
            // The list's own section inset already leaves ~24pt above the icon, so dropping
            // the item's inset halves the gap between the navigation bar and the hero icon.
            return PatchgramLogoItem(presentationData: presentationData, title: patchgramLocalized("Patchgram Premium"), version: nil, iconSize: 128.0, topInset: 0.0, imageName: "PatchgramPremiumHeroIcon", tintImage: false, sectionId: self.section)
        case .featureHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("WHAT'S INCLUDED"), sectionId: self.section)
        case let .feature(feature, enabled):
            return PatchgramPremiumFeatureItem(presentationData: presentationData, title: patchgramLocalized(feature.title), subtitle: patchgramLocalized(feature.subtitle), symbolName: feature.symbolName, sectionId: self.section, action: enabled ? { actions.openFeature(feature) } : nil)
        case .aboutHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ABOUT PATCHGRAM PREMIUM"), sectionId: self.section)
        case .about:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Patchgram is built and maintained by a small team, outside any store's featured lists. A subscription is what pays for that work: the servers the client talks to, the time that goes into each release, and the features that arrive next. Thank you for keeping it going.")), sectionId: self.section)
        case .legal:
            // The link is marked on the policy's name rather than the whole sentence, the way the
            // fork's other in-text links are, so the tap target reads as a link and not as a
            // paragraph that happens to be tappable.
            let text = NSMutableAttributedString(
                string: patchgramLocalized("By subscribing to Patchgram Premium you agree to the Patchgram Terms of Use and the Patchgram Privacy Policy."),
                font: Font.regular(presentationData.fontSize.itemListBaseHeaderFontSize),
                textColor: presentationData.theme.list.freeTextColor
            )
            for (title, target) in [("Patchgram Terms of Use", "terms"), ("Patchgram Privacy Policy", "privacy")] {
                let linkRange = (text.string as NSString).range(of: patchgramLocalized(title))
                if linkRange.location != NSNotFound {
                    text.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: target, range: linkRange)
                    // `.custom` renders the string exactly as given — unlike `.markdown`, it colours
                    // nothing itself — so the accent has to be set here or the link reads as plain text.
                    text.addAttribute(.foregroundColor, value: presentationData.theme.list.itemAccentColor, range: linkRange)
                }
            }
            return ItemListTextItem(presentationData: presentationData, text: .custom(context: actions.context, string: text), sectionId: self.section, linkAction: { action in
                switch action {
                case let .tap(target):
                    if target == "terms" {
                        actions.openTermsOfUse()
                    } else {
                        actions.openPrivacyPolicy()
                    }
                }
            })
        case .actionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ACTIONS"), sectionId: self.section)
        case .restore:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Restore purchases"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: actions.restore)
        case .refresh:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Refresh status"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: actions.refresh)
        case .disconnect:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Disconnect this device"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: actions.disconnect)
        }
    }
}

/// The day a subscription runs to, for the button that says it is running. Date only: the button is
/// one line and the hour is noise at that size. Follows the fork's menu language rather than the
/// system locale, so the date reads the same way as the words beside it.
private func patchgramPremiumExpiryDay(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: patchgramCurrentMenuLanguage() == .russian ? "ru_RU" : "en_US")
    formatter.dateStyle = .medium
    formatter.timeStyle = .none
    return formatter.string(from: date)
}

private final class PatchgramPremiumActions {
    let context: AccountContext
    let activate: () -> Void
    let refresh: () -> Void
    let disconnect: () -> Void
    let purchase: () -> Void
    let restore: () -> Void
    let openPrivacyPolicy: () -> Void
    let openTermsOfUse: () -> Void
    let openSupport: () -> Void
    let openFeature: (PatchgramPremiumFeature) -> Void

    init(context: AccountContext, activate: @escaping () -> Void, refresh: @escaping () -> Void, disconnect: @escaping () -> Void, purchase: @escaping () -> Void, restore: @escaping () -> Void, openPrivacyPolicy: @escaping () -> Void, openTermsOfUse: @escaping () -> Void, openSupport: @escaping () -> Void, openFeature: @escaping (PatchgramPremiumFeature) -> Void) {
        self.context = context
        self.activate = activate
        self.refresh = refresh
        self.disconnect = disconnect
        self.purchase = purchase
        self.restore = restore
        self.openPrivacyPolicy = openPrivacyPolicy
        self.openTermsOfUse = openTermsOfUse
        self.openSupport = openSupport
        self.openFeature = openFeature
    }
}

public func patchgramPremiumController(context: AccountContext) -> ViewController {
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var activationInProgress = false
    var premiumActive = false

    let openActivationUrl: (String) -> Void = { url in
        let sharedContext = context.sharedContext
        PatchgramPremiumManager.shared.resolveActivationAccount(currentId: context.account.peerId.id._internalGetInt64Value()) { telegramId in
            activationInProgress = false
            guard let telegramId else {
                presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Connection Error"), text: patchgramLocalized("Could not reach the Patchgram server. Check your connection and try again."), actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]))
                return
            }
            let _ = (sharedContext.activeAccountContexts |> take(1) |> deliverOnMainQueue).start(next: { accounts in
                guard let target = accounts.accounts.first(where: { $0.1.account.peerId.id._internalGetInt64Value() == telegramId }) else { return }
                let botUrl = PatchgramVerificationConfiguration.currentBotURL(url)
                let openInBot = {
                    sharedContext.switchToAccountAndOpenUrl(id: target.0, url: botUrl)
                }
                // The account that owns the subscription confirms this device in the background,
                // whichever account is open; switching to it and opening the bot is the fallback.
                guard let parsed = URL(string: botUrl) else {
                    openInBot()
                    return
                }
                patchgramConfirmThroughBot(context: target.1, url: parsed, fallback: openInBot)
            })
        }
    }

    let openUrl: (String) -> Void = { url in
        context.sharedContext.openExternalUrl(
            context: context,
            urlContext: .generic,
            url: PatchgramVerificationConfiguration.currentBotURL(url),
            forceExternal: false,
            presentationData: context.sharedContext.currentPresentationData.with { $0 },
            navigationController: getNavigationControllerImpl?(),
            dismissInput: {}
        )
    }

    let presentAlert: (String, String) -> Void = { title, text in
        let alert = textAlertController(
            context: context,
            title: title,
            text: text,
            actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]
        )
        presentControllerImpl?(alert)
    }

    let presentPurchaseError: () -> Void = {
        presentAlert(
            patchgramLocalized("Purchase Error"),
            patchgramLocalized("Could not activate the subscription. Check your connection and try again from the Premium screen.")
        )
    }

    // Hands a paid transaction to the backend and keeps it open until it is settled one way or the
    // other. A transaction is only finished once the term it paid for exists — or once the server
    // says it never will — so a failure here leaves it queued for the next attempt rather than
    // spending it. `resume` is what the footer calls when a buyer comes back to an unsettled one.
    let resume: (PatchgramPurchaseManager.PendingPurchase) -> Void = { purchase in
        PatchgramPremiumManager.shared.redeemAppStorePurchase(
            signedTransaction: purchase.signedTransaction,
            openConfirmation: { url in
                // The buyer stays on this screen: the account they are on confirms the purchase in
                // the background, and the bot chat opens only if that cannot finish.
                patchgramConfirmThroughBot(context: context, url: url, fallback: {
                    openUrl(url.absoluteString)
                })
            },
            completion: { outcome in
                switch outcome {
                case .granted:
                    PatchgramPurchaseManager.shared.finish(transactionId: purchase.transactionId)
                    PatchgramPremiumManager.shared.refreshNow()
                case .rejected:
                    // Terminal: nothing will ever come of this transaction, so stop holding it open
                    // and let the buyer see an ordinary failure rather than a permanent spinner.
                    PatchgramPurchaseManager.shared.finish(transactionId: purchase.transactionId)
                    presentPurchaseError()
                case .failed:
                    presentPurchaseError()
                }
            }
        )
    }

    let actions = PatchgramPremiumActions(
        context: context,
        activate: {
            guard !activationInProgress else { return }
            activationInProgress = true
            PatchgramPremiumManager.shared.beginActivation { url in
                guard let url else {
                    activationInProgress = false
                    let alert = textAlertController(
                        context: context,
                        title: patchgramLocalized("Connection Error"),
                        text: patchgramLocalized("Could not reach the Patchgram server. Check your connection and try again."),
                        actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]
                    )
                    presentControllerImpl?(alert)
                    return
                }
                openActivationUrl(url.absoluteString)
            }
        },
        refresh: {
            PatchgramPremiumManager.shared.refreshNow()
        },
        disconnect: {
            PatchgramPremiumManager.shared.deactivateThisDevice()
        },
        purchase: {
            PatchgramPurchaseManager.shared.purchase { outcome in
                switch outcome {
                case let .purchased(purchase):
                    resume(purchase)
                case .deferred:
                    presentAlert(
                        patchgramLocalized("Purchase Pending"),
                        patchgramLocalized("The purchase needs approval. Premium activates here as soon as it goes through.")
                    )
                case .cancelled:
                    break
                case .failed:
                    presentPurchaseError()
                }
            }
        },
        restore: {
            PatchgramPurchaseManager.shared.restore { recovered in
                // Two ways back in, and both matter. A transaction Apple still knows about is
                // replayed; a subscription bought on another device — or through the bot — lives on
                // the backend against a Telegram account and comes back by activating this device.
                if let recovered {
                    resume(recovered)
                } else {
                    PatchgramPremiumManager.shared.refreshNow()
                }
            }
        },
        openPrivacyPolicy: {
            openUrl("https://example.com/privacy")
        },
        openTermsOfUse: {
            openUrl("https://example.com/terms")
        },
        openSupport: {
            openUrl("https://t.me/\(PatchgramVerificationConfiguration.botUsername)")
        },
        openFeature: { feature in
            guard premiumActive else { return }
            getNavigationControllerImpl?()?.pushViewController(patchgramPremiumFeatureSettingsController(context: context, feature: feature))
        }
    )

    PatchgramPurchaseManager.shared.load()
    // `accountEntitlement` is written `true` from `state.active` alone and is not cleared when a
    // subscription lapses, so a stale `true` would keep offering Activate to somebody who should be
    // offered a purchase. Asking on every open is what makes the answer below worth reading; the
    // manager coalesces the request, so reopening the screen costs nothing.
    PatchgramPremiumManager.shared.refreshNow()

    // Enrolling this device costs two round trips to Apple's attestation servers, and doing that on
    // the tap is what put two or three seconds between pressing Activate and the bot opening. Start
    // it now, while nobody is waiting on it.
    PatchgramPremiumManager.shared.prewarmActivation()

    // A transaction may be waiting from a previous run — the app was killed mid-flow, or Apple only
    // just approved it. Asking on open is what turns the footer into "finish activation".
    PatchgramPurchaseManager.shared.refreshPending()

    // The screen's real title is the wordmark under the hero icon; this is the copy of it that the
    // navigation bar shows once the wordmark has scrolled underneath, as Telegram Premium does.
    // Built here rather than from the state signal so its identity survives every state update.
    let navigationTitleView = PatchgramNavigationTitleView(title: patchgramLocalized("Patchgram Premium"), theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    navigationTitleView.updateTitleAlpha(0.0, transition: .immediate)

    let signal = combineLatest(queue: .mainQueue(),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
        context.sharedContext.presentationData,
        PatchgramPremiumManager.shared.state,
        PatchgramPurchaseManager.shared.offer,
        PatchgramPremiumManager.shared.accountEntitlement,
        PatchgramPurchaseManager.shared.pending,
        PatchgramPremiumManager.shared.testFlightPaymentAccounts
    )
    |> deliverOnMainQueue
    |> map { accountPeer, presentationData, state, offer, accountEntitled, pending, testFlightPaymentAccounts -> (ItemListControllerState, (ItemListNodeState, Any)) in
        // On the main queue, by the `combineLatest` above.
        navigationTitleView.update(theme: presentationData.theme)
        premiumActive = state.active
        
        var entries: [PatchgramPremiumEntry] = []
        let accent = presentationData.theme.list.itemAccentColor
        entries.append(.hero)
        entries.append(.featureHeader)
        entries.append(.feature(.extendedEssentials, state.active))
        entries.append(.feature(.accounts, state.active))
        entries.append(.feature(.calls, state.active))
        entries.append(.feature(.export, state.active))
        entries.append(.feature(.ads, state.active))
        entries.append(.aboutHeader)
        entries.append(.about)
        entries.append(.legal)
        entries.append(.actionsHeader)
        // Apple requires a non-renewing subscription to be restorable, and it has to work for a
        // buyer who has nothing on this device yet — so the row is always here, not only when the
        // screen already believes something is owed.
        entries.append(.restore)
        entries.append(.refresh)
        if state.active {
            entries.append(.disconnect)
        }

        // The pill says the one thing the account can do next. Activation used to be a row in the
        // Actions section; it lives here now, so there is one place to press and not two.
        let footerTitle: String
        let footerEnabled: Bool
        let footerAction: () -> Void
        let footerCaption: String?
        let supportCaption = patchgramLocalized("Need help? Contact support.")
        if let pending, !state.active {
            // Paid for, not yet settled. Nothing else on this screen matters until it is: offering
            // Subscribe here would sell the same month twice, and Activate would not spend the
            // transaction that is already owed.
            footerTitle = patchgramLocalized("Finish activation")
            footerEnabled = true
            footerAction = { resume(pending) }
            footerCaption = supportCaption
        } else if state.active {
            // The screen no longer carries a status block, so this button is the only place the
            // subscription can say how long it has left. Without a date from the server it just
            // says it is active rather than inventing one.
            if let expiresAt = state.expiresAt {
                footerTitle = patchgramLocalizedFormat("Active until %@", patchgramPremiumExpiryDay(expiresAt))
            } else {
                footerTitle = patchgramLocalized("Active")
            }
            footerEnabled = false
            footerAction = {}
            footerCaption = nil
        } else if state.entitled == true || accountEntitled {
            // `accountEntitled` is the backend's answer for the Telegram accounts signed in here. It
            // outlives the device session, so it is still true after Disconnect clears `entitled` —
            // which is what used to leave the screen with a dead Subscribe button and no way back.
            footerTitle = patchgramLocalized("Activate")
            footerEnabled = true
            footerAction = actions.activate
            footerCaption = supportCaption
        } else if let offer {
            footerTitle = patchgramLocalizedFormat("Get 30 days for %@", offer.displayPrice)
            footerEnabled = true
            footerAction = actions.purchase
            // The purchase lands on the account this screen was opened from, without a step in the bot
            // that used to say so, so the caption says it before the buyer pays.
            let linkedAccount = accountPeer.map { peer -> String in
                if let username = peer.addressName, !username.isEmpty {
                    return "@" + username
                }
                return peer.compactDisplayTitle
            }
            footerCaption = patchgramLocalized("One-time payment for 30 days. No automatic renewal.")
                + (linkedAccount.map { "\n" + patchgramLocalizedFormat("Premium will be linked to %@.", $0) } ?? "")
                + "\n" + supportCaption
        } else {
            // No product resolved from the App Store yet, so there is nothing to buy. A live-looking
            // button that fails on tap would be worse than one that says so by being grey.
            footerTitle = patchgramLocalized("Get 30 days")
            footerEnabled = false
            footerAction = {}
            footerCaption = supportCaption
        }
        let footerItem = PatchgramActionFooterItem(
            theme: presentationData.theme,
            title: footerTitle,
            isEnabled: footerEnabled,
            followsKeyboard: false,
            // The height the fork's other primary buttons stand at — the Add button on the
            // .session import screen is the same 50.
            pillHeight: 50.0,
            fillColor: accent,
            caption: footerCaption,
            action: footerAction,
            captionAction: actions.openSupport
        )

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(""),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back"))
        )
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, footerItem: footerItem, animateChanges: false)
        return (controllerState, (listState, actions))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationItem.titleView = navigationTitleView
    patchgramInstallHeroNavigation(controller: controller, titleView: navigationTitleView)
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
