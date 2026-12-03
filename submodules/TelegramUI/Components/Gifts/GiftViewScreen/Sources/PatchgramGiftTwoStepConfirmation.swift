import Display
import AccountContext
import PatchgramGiftGuardUI

// Keep the existing GiftViewScreen API while the implementation lives below both gift screens.
public typealias PatchgramProtectedGiftAction = PatchgramGiftGuardUI.PatchgramProtectedGiftAction

public func patchgramConfirmProtectedGiftAction(
    context: AccountContext,
    controller: ViewController,
    action: PatchgramProtectedGiftAction,
    completion: @escaping () -> Void
) {
    PatchgramGiftGuardUI.patchgramConfirmProtectedGiftAction(context: context, controller: controller, action: action, completion: completion)
}

public func patchgramErrorTextWithServerReason(_ text: String) -> String {
    return PatchgramGiftGuardUI.patchgramErrorTextWithServerReason(text)
}
