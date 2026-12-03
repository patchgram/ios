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

// Shared between the Patchgram settings screen (which lets the user pick and set up a method) and
// the gift screens (which ask for it). Lives in its own module because those two sit on opposite
// sides of the dependency graph and neither can import the other.

// The label for the device's own biometry, so the settings row and the prompts say "Touch ID" on a
// Touch ID device instead of naming a sensor it does not have. A device with no biometry but an
// enrolled system passcode still satisfies device-owner authentication, so it gets its own label.
public func patchgramGiftGuardBiometricName() -> String {
    switch LocalAuth.biometricAuthentication {
    case .touchId:
        return "Touch ID"
    case .faceId:
        return "Face ID"
    case .none:
        return LocalAuth.isDeviceOwnerAuthenticationAvailable ? patchgramLocalized("Device Passcode") : "Face ID"
    }
}

public func patchgramGiftGuardMethodTitle(_ method: PatchgramGiftGuardMethod) -> String {
    switch method {
    case .twoStep:
        return patchgramLocalized("Two-Step Verification")
    case .biometrics:
        return patchgramGiftGuardBiometricName()
    case .passcode:
        return patchgramLocalized("Local Password")
    }
}

// Whether the chosen method can actually be asked for on this device right now.
//
// A guard that refuses everything is not protection, it is a lockout: the actions it blocks are the
// owner's own, and somebody holding an unlocked phone is not stopped by an alert either. So a method
// that cannot be satisfied — biometrics with nothing enrolled and no device passcode, a local
// password that was never set, which is the state after any restore since the password lives in the
// keychain — steps aside instead. The stored choice is never rewritten, so enrolling biometry or
// setting the password brings the guard straight back.
public func patchgramGiftGuardMethodIsAvailable(_ method: PatchgramGiftGuardMethod) -> Bool {
    switch method {
    case .twoStep:
        // Verified by Telegram rather than by this device, so there is nothing local to be missing.
        return true
    case .biometrics:
        return LocalAuth.isDeviceOwnerAuthenticationAvailable
    case .passcode:
        return PatchgramGiftGuardPasscode.isSet
    }
}

// Single-field local-password sheet. `validate` decides whether the entered value is accepted, so the
// same sheet serves both "confirm this action" and "prove the current password before changing it".
public func patchgramPresentGiftGuardPasscodePrompt(
    context: AccountContext,
    controller: ViewController,
    title: String,
    text: String,
    validate: @escaping (String) -> Bool,
    completion: @escaping () -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let inputState = AlertInputFieldComponent.ExternalState()
    let doneIsEnabled = inputState.valueSignal
    |> map { !$0.isEmpty }

    var applyImpl: (() -> Void)?
    var dismissImpl: (() -> Void)?

    let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
        AnyComponentWithIdentity(
            id: "title",
            component: AnyComponent(AlertTitleComponent(title: title))
        ),
        AnyComponentWithIdentity(
            id: "text",
            component: AnyComponent(AlertTextComponent(content: .plain(text)))
        ),
        AnyComponentWithIdentity(
            id: "input",
            component: AnyComponent(AlertInputFieldComponent(
                context: context,
                placeholder: patchgramLocalized("Local Password"),
                isSecureTextEntry: true,
                isInitiallyFocused: true,
                externalState: inputState,
                returnKeyAction: {
                    applyImpl?()
                }
            ))
        )
    ]

    let alertController = AlertScreen(
        configuration: AlertScreen.Configuration(allowInputInset: true),
        content: content,
        actions: [
            .init(title: strings.Common_Cancel),
            .init(
                title: patchgramLocalized("Confirm"),
                type: .default,
                action: {
                    applyImpl?()
                },
                autoDismiss: false,
                isEnabled: doneIsEnabled
            )
        ],
        updatedPresentationData: (presentationData, context.sharedContext.presentationData)
    )

    applyImpl = {
        let value = inputState.value
        guard !value.isEmpty else {
            return
        }
        if validate(value) {
            dismissImpl?()
            completion()
        } else {
            inputState.animateError()
        }
    }
    dismissImpl = { [weak alertController] in
        alertController?.dismiss(completion: nil)
    }
    controller.present(alertController, in: .window(.root))
}

// Sets (or replaces) the gift local password: enter it once, then repeat it. `completion` runs only
// after the new password has actually been written.
//
// The caller is responsible for having proved the *current* password first when replacing one.
public func patchgramSetupGiftGuardPasscode(
    context: AccountContext,
    controller: ViewController,
    completion: @escaping () -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let minimumLength = 4

    let presentFailure: (ViewController, String) -> Void = { controller, text in
        controller.present(textAlertController(
            context: context,
            title: nil,
            text: text,
            actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
        ), in: .window(.root))
    }

    // The first prompt validates the length itself, but a mismatch between the two entries can only
    // be detected after both, so it is reported and the flow restarts.
    var pendingFirstValue: String?
    patchgramPresentGiftGuardPasscodePrompt(
        context: context,
        controller: controller,
        title: patchgramLocalized("Local Password"),
        text: patchgramLocalizedFormat("At least %d characters. Used only to confirm gift actions.", minimumLength),
        validate: { value in
            guard value.count >= minimumLength else {
                return false
            }
            pendingFirstValue = value
            return true
        },
        completion: { [weak controller] in
            guard let controller, let firstValue = pendingFirstValue else {
                return
            }
            pendingFirstValue = nil
            patchgramPresentGiftGuardPasscodePrompt(
                context: context,
                controller: controller,
                title: patchgramLocalized("Repeat Password"),
                text: patchgramLocalized("Enter the same password again."),
                validate: { value in
                    return value == firstValue
                },
                completion: { [weak controller] in
                    guard let controller else {
                        return
                    }
                    if PatchgramGiftGuardPasscode.set(firstValue) {
                        completion()
                    } else {
                        presentFailure(controller, patchgramLocalized("Could not save the password. Try again."))
                    }
                }
            )
        }
    )
}

// Asks for the account's Two-Step Verification password and verifies it against Telegram.
//
// Shared by the gift-action confirmation and by the local-password reset, which needs a credential
// that cannot itself be lost with a forgotten password.
public func patchgramConfirmWithAccountTwoStep(
    context: AccountContext,
    controller: ViewController,
    title: String,
    text: String,
    completion: @escaping () -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let _ = (context.engine.auth.twoStepVerificationConfiguration()
    |> take(1)
    |> deliverOnMainQueue).start(next: { [weak controller] configuration in
        guard let controller else {
            return
        }
        guard case .set = configuration else {
            controller.present(textAlertController(
                context: context,
                title: patchgramLocalized("Two-Step Verification Required"),
                text: patchgramLocalized("Set up Two-Step Verification before using protected gift actions."),
                actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
            ), in: .window(.root))
            return
        }

        let inputState = AlertInputFieldComponent.ExternalState()
        let doneIsEnabled = inputState.valueSignal
        |> map { !$0.isEmpty }
        let doneInProgress = ValuePromise<Bool>(false)

        var applyImpl: (() -> Void)?
        var dismissImpl: (() -> Void)?
        var isChecking = false

        let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
            AnyComponentWithIdentity(
                id: "title",
                component: AnyComponent(AlertTitleComponent(title: title))
            ),
            AnyComponentWithIdentity(
                id: "text",
                component: AnyComponent(AlertTextComponent(content: .plain(text)))
            ),
            AnyComponentWithIdentity(
                id: "input",
                component: AnyComponent(AlertInputFieldComponent(
                    context: context,
                    placeholder: strings.Channel_OwnershipTransfer_PasswordPlaceholder,
                    isSecureTextEntry: true,
                    isInitiallyFocused: true,
                    externalState: inputState,
                    returnKeyAction: {
                        applyImpl?()
                    }
                ))
            )
        ]

        let alertController = AlertScreen(
            configuration: AlertScreen.Configuration(allowInputInset: true),
            content: content,
            actions: [
                .init(title: strings.Common_Cancel),
                .init(
                    title: patchgramLocalized("Confirm"),
                    type: .default,
                    action: {
                        applyImpl?()
                    },
                    autoDismiss: false,
                    isEnabled: doneIsEnabled,
                    progress: doneInProgress.get()
                )
            ],
            updatedPresentationData: (presentationData, context.sharedContext.presentationData)
        )

        applyImpl = {
            guard !inputState.value.isEmpty, !isChecking else {
                return
            }
            isChecking = true
            doneInProgress.set(true)
            let _ = (context.engine.auth.requestTwoStepVerifiationSettings(password: inputState.value)
            |> deliverOnMainQueue).start(next: { _ in
                dismissImpl?()
                completion()
            }, error: { [weak controller] error in
                isChecking = false
                doneInProgress.set(false)
                switch error {
                case .invalidPassword:
                    inputState.animateError()
                case .limitExceeded:
                    dismissImpl?()
                    controller?.present(textAlertController(
                        context: context,
                        title: nil,
                        text: strings.TwoStepAuth_FloodError,
                        actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
                    ), in: .window(.root))
                case .generic:
                    dismissImpl?()
                    controller?.present(textAlertController(
                        context: context,
                        title: nil,
                        text: strings.Login_UnknownError,
                        actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
                    ), in: .window(.root))
                }
            })
        }
        dismissImpl = { [weak alertController] in
            alertController?.dismiss(completion: nil)
        }
        controller.present(alertController, in: .window(.root))
    })
}
