import Foundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import PresentationDataUtils
import AlertComponent
import AlertInputFieldComponent
import LocalAuth
import PatchgramDesignCore

public enum PatchgramProtectedGiftAction {
    case purchase
    case send
    case gridSend
    case transfer
    case sale
    case conversion
    case upgrade
    case offer
    case offerResponse
    case auctionBid
    case craft
    case profile
    case removeDetails
    case wear

    fileprivate var localizedDescription: String {
        switch self {
        case .purchase:
            return patchgramLocalized("purchase this gift")
        case .send:
            return patchgramLocalized("send this gift")
        case .gridSend:
            return patchgramLocalized("send this grid of gifts")
        case .transfer:
            return patchgramLocalized("transfer this gift")
        case .sale:
            return patchgramLocalized("change this gift's sale status")
        case .conversion:
            return patchgramLocalized("convert this gift")
        case .upgrade:
            return patchgramLocalized("upgrade this gift")
        case .offer:
            return patchgramLocalized("send this gift offer")
        case .offerResponse:
            return patchgramLocalized("respond to this gift offer")
        case .auctionBid:
            return patchgramLocalized("place this gift auction bid")
        case .craft:
            return patchgramLocalized("craft these gifts")
        case .profile:
            return patchgramLocalized("change your profile gifts")
        case .removeDetails:
            return patchgramLocalized("remove this gift's original details")
        case .wear:
            return patchgramLocalized("change your worn gift")
        }
    }

    fileprivate var scope: PatchgramGiftTwoStepScope {
        switch self {
        case .purchase:
            return .purchases
        case .send:
            return .sending
        case .gridSend:
            return .gridSending
        case .transfer:
            return .transfers
        case .sale, .offer, .offerResponse:
            return .salesAndOffers
        case .conversion, .upgrade, .removeDetails:
            return .upgradesAndConversions
        case .auctionBid, .craft:
            return .auctionsAndCrafting
        case .profile, .wear:
            return .profileChanges
        }
    }
}

public func patchgramConfirmProtectedGiftAction(
    context: AccountContext,
    controller: ViewController,
    action: PatchgramProtectedGiftAction,
    completion: @escaping () -> Void
) {
    // The last condition is what keeps a configuration from locking gift actions away: a method
    // this device cannot satisfy means no guard, not a refusal. See
    // `patchgramGiftGuardMethodIsAvailable`.
    guard PatchgramRuntime.confirmGiftActionsWithTwoStep,
          PatchgramRuntime.giftTwoStepScopes.contains(action.scope),
          patchgramGiftGuardMethodIsAvailable(PatchgramRuntime.giftTwoStepMethod) else {
        completion()
        return
    }

    // The method is the user's explicit choice, not a capability probe. Falling back silently the
    // way this used to — biometrics whenever the device has them, Two-Step otherwise — meant the
    // prompt could differ from what the settings screen said it would be.
    switch PatchgramRuntime.giftTwoStepMethod {
    case .biometrics:
        let _ = (LocalAuth.deviceOwnerAuth(reason: patchgramLocalizedFormat("Authenticate to %@.", action.localizedDescription))
        |> deliverOnMainQueue).start(next: { authenticated in
            if authenticated {
                completion()
            }
        })
        return
    case .passcode:
        patchgramPresentGiftGuardPasscodePrompt(
            context: context,
            controller: controller,
            title: patchgramLocalized("Confirm Gift Action"),
            text: patchgramLocalizedFormat("Enter your local password to %@.", action.localizedDescription),
            validate: { value in
                return PatchgramGiftGuardPasscode.verify(value)
            },
            completion: completion
        )
        return
    case .twoStep:
        break
    }

    patchgramConfirmWithAccountTwoStep(
        context: context,
        controller: controller,
        title: patchgramLocalized("Confirm Gift Action"),
        text: patchgramLocalizedFormat("Enter your Two-Step Verification password to %@.", action.localizedDescription),
        completion: completion
    )
}


/// The app's own message with what the server said underneath it.
///
/// The app's wording explains what went wrong in the user's terms and is usually all anyone needs;
/// the server's code is what makes an unexpected refusal reportable instead of a shrug. Nothing is
/// added when the server said nothing.
public func patchgramErrorTextWithServerReason(_ text: String) -> String {
    guard let reason = PatchgramRuntime.patchgramTakeServerError() else {
        return text
    }
    return "\(text)\n\n\(reason)"
}
