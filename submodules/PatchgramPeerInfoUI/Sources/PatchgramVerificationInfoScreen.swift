import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import ComponentFlow
import ViewControllerComponent
import SheetComponent
import BalancedTextComponent
import MultilineTextComponent
import BundleIconComponent
import InfoParagraphComponent
import ButtonComponent
import PatchgramLegacyUI

private final class PatchgramVerificationInfoContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let dismiss: () -> Void

    init(context: AccountContext, dismiss: @escaping () -> Void) {
        self.context = context
        self.dismiss = dismiss
    }

    static func ==(lhs: PatchgramVerificationInfoContent, rhs: PatchgramVerificationInfoContent) -> Bool {
        return lhs.context === rhs.context
    }

    static var body: Body {
        let logo = Child(Image.self)
        let title = Child(BalancedTextComponent.self)
        let description = Child(MultilineTextComponent.self)
        let list = Child(List<Empty>.self)
        let closeButton = Child(ButtonComponent.self)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let component = context.component
            let theme = environment.theme
            let textColor = theme.actionSheet.primaryTextColor
            let secondaryTextColor = theme.actionSheet.secondaryTextColor
            let accentColor = theme.actionSheet.controlAccentColor
            let sideInset: CGFloat = 30.0 + environment.safeInsets.left
            let textSideInset: CGFloat = 30.0 + environment.safeInsets.left
            let spacing: CGFloat = 16.0
            var contentSize = CGSize(width: context.availableSize.width, height: 28.0)

            let logo = logo.update(
                component: Image(
                    image: UIImage(bundleImageName: "PatchgramLogo")?.withRenderingMode(.alwaysTemplate),
                    tintColor: textColor,
                    size: CGSize(width: 96.0, height: 96.0),
                    contentMode: .scaleAspectFit
                ),
                availableSize: CGSize(width: 96.0, height: 96.0),
                transition: .immediate
            )
            context.add(logo.position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + logo.size.height / 2.0)))
            contentSize.height += logo.size.height + 12.0

            let title = title.update(
                component: BalancedTextComponent(
                    text: .plain(NSAttributedString(string: patchgramLocalized("Support Development"), font: Font.bold(24.0), textColor: textColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.1
                ),
                availableSize: CGSize(width: context.availableSize.width - textSideInset * 2.0, height: context.availableSize.height),
                transition: .immediate
            )
            context.add(title.position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + title.size.height / 2.0)))
            contentSize.height += title.size.height + 8.0

            let description = description.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: patchgramLocalized("By supporting the project, you not only contribute to its development but also get a unique badge."),
                        font: Font.regular(16.0),
                        textColor: secondaryTextColor,
                        paragraphAlignment: .center
                    )),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                ),
                availableSize: CGSize(width: context.availableSize.width - textSideInset * 2.0, height: context.availableSize.height),
                transition: context.transition
            )
            context.add(description.position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + description.size.height / 2.0)))
            contentSize.height += description.size.height + spacing

            let learnMoreURL = PatchgramVerificationConfiguration.learnMoreURL
            let items: [AnyComponentWithIdentity<Empty>] = [
                AnyComponentWithIdentity(id: "donation", component: AnyComponent(InfoParagraphComponent(
                    title: patchgramLocalized("Buy in Official Bot"),
                    titleColor: textColor,
                    text: patchgramLocalizedFormat("Support the project through the official bot [@patchgrambot](%@).", learnMoreURL),
                    textColor: secondaryTextColor,
                    accentColor: accentColor,
                    iconName: "Chat/Context Menu/Ton",
                    iconColor: accentColor,
                    action: {
                        guard let navigationController = environment.controller()?.navigationController as? NavigationController else {
                            return
                        }
                        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                        component.context.sharedContext.openExternalUrl(
                            context: component.context,
                            urlContext: .generic,
                            url: learnMoreURL,
                            forceExternal: false,
                            presentationData: presentationData,
                            navigationController: navigationController,
                            dismissInput: {}
                        )
                    }
                ))),
                AnyComponentWithIdentity(id: "badge", component: AnyComponent(InfoParagraphComponent(
                    title: patchgramLocalized("Receive Your Badge"),
                    titleColor: textColor,
                    text: patchgramLocalized("After payment verification, you will receive a unique badge that will be displayed on your profile and visible to other users."),
                    textColor: secondaryTextColor,
                    accentColor: accentColor,
                    iconName: "PatchgramVerificationBadge",
                    iconColor: accentColor
                )))
            ]
            let list = list.update(
                component: List(items),
                availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: 10000.0),
                transition: context.transition
            )
            context.add(list.position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + list.size.height / 2.0)))
            contentSize.height += list.size.height + spacing

            let closeButton = closeButton.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.85)
                    ),
                    content: AnyComponentWithIdentity(
                        id: "close",
                        component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(
                            string: patchgramLocalized("Close"),
                            font: Font.semibold(17.0),
                            textColor: theme.list.itemCheckColors.foregroundColor,
                            paragraphAlignment: .center
                        ))))
                    ),
                    isEnabled: true,
                    displaysProgress: false,
                    action: {
                        component.dismiss()
                    }
                ),
                availableSize: CGSize(width: context.availableSize.width - sideInset * 2.0, height: 52.0),
                transition: context.transition
            )
            context.add(closeButton.position(CGPoint(x: context.availableSize.width / 2.0, y: contentSize.height + closeButton.size.height / 2.0)).cornerRadius(10.0))
            contentSize.height += closeButton.size.height + max(environment.safeInsets.bottom, 16.0)

            return contentSize
        }
    }
}

private final class PatchgramVerificationInfoSheet: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext

    init(context: AccountContext) {
        self.context = context
    }

    static func ==(lhs: PatchgramVerificationInfoSheet, rhs: PatchgramVerificationInfoSheet) -> Bool {
        return lhs.context === rhs.context
    }

    static var body: Body {
        let sheet = Child(SheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        let externalState = SheetComponent<EnvironmentType>.ExternalState()

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller
            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(PatchgramVerificationInfoContent(context: context.component.context, dismiss: {
                        animateOut.invoke(Action { _ in controller()?.dismiss(completion: nil) })
                    })),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    externalState: externalState,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    SheetComponentEnvironment(
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.metrics.widthClass == .regular,
                        hasInputHeight: !environment.inputHeight.isZero,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            if animated {
                                animateOut.invoke(Action { _ in controller()?.dismiss(completion: nil) })
                            } else {
                                controller()?.dismiss(completion: nil)
                            }
                        }
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet.position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0)))
            return context.availableSize
        }
    }
}

public final class PatchgramVerificationInfoScreen: ViewControllerComponentContainer {
    public init(context: AccountContext) {
        super.init(
            context: context,
            component: PatchgramVerificationInfoSheet(context: context),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
        self.automaticallyControlPresentationContextLayout = false
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        self.view.disablesInteractiveModalDismiss = false
    }
}
