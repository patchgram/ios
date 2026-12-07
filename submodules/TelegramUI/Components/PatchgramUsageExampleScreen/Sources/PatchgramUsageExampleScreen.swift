import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import ComponentFlow
import ViewControllerComponent
import SheetComponent
import MultilineTextComponent
import BalancedTextComponent
import BundleIconComponent
import ButtonComponent
import PlainButtonComponent
import GlassBarButtonComponent
import LottieComponent
import PremiumUI
import BlurredBackgroundComponent
import PatchgramDesignCore

// A "Show example usage" sheet: the post's video playing in a phone frame, with the feature's name and
// description under it. The description lives in the client (PatchgramLocalizable, translated); only the video
// comes from the post in the tips channel (`PatchgramUsageExamples`), so it can be replaced without a build.
// If the post has no video or does not load, the phone stays empty with its shimmer.
//
// Old Design draws the sheet's chrome as 12.0 did: a 30pt blurred close cross on the right and a 50pt button
// with 10pt corners (the sheet itself turns legacy on its own, SheetComponent.Style.patchgramResolved).

/// The background: the app icon's black-to-graphite gradient, kept moving like the Premium demos' gradient.
private let usageExampleGradientColors: [UIColor] = [
    UIColor(rgb: 0x4a4a4e),
    UIColor(rgb: 0x2c2c2e),
    UIColor(rgb: 0x161618),
    UIColor(rgb: 0x0a0a0b)
]

private func usageExampleCloseImage() -> UIImage? {
    return generateImage(CGSize(width: 30.0, height: 30.0), contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setLineWidth(2.0)
        context.setLineCap(.round)
        context.setStrokeColor(UIColor.white.cgColor)
        context.move(to: CGPoint(x: 10.0, y: 10.0))
        context.addLine(to: CGPoint(x: 20.0, y: 20.0))
        context.strokePath()
        context.move(to: CGPoint(x: 20.0, y: 10.0))
        context.addLine(to: CGPoint(x: 10.0, y: 20.0))
        context.strokePath()
    })
}

private let usageExampleLegacyCloseImage = usageExampleCloseImage()

public struct PatchgramUsageExampleScreenStrings: Equatable {
    public let understood: String
    public let openPost: String

    public init(understood: String, openPost: String) {
        self.understood = understood
        self.openPost = openPost
    }
}

private final class UsageExampleSheetContent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let title: String
    let text: String
    let postUrl: String
    let phoneArea: PatchgramUsageExampleScreen.PhoneArea
    let strings: PatchgramUsageExampleScreenStrings
    let openPost: () -> Void
    let dismiss: () -> Void

    init(context: AccountContext, title: String, text: String, postUrl: String, phoneArea: PatchgramUsageExampleScreen.PhoneArea, strings: PatchgramUsageExampleScreenStrings, openPost: @escaping () -> Void, dismiss: @escaping () -> Void) {
        self.context = context
        self.title = title
        self.text = text
        self.postUrl = postUrl
        self.phoneArea = phoneArea
        self.strings = strings
        self.openPost = openPost
        self.dismiss = dismiss
    }

    static func ==(lhs: UsageExampleSheetContent, rhs: UsageExampleSheetContent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.title != rhs.title || lhs.text != rhs.text || lhs.postUrl != rhs.postUrl || lhs.phoneArea != rhs.phoneArea || lhs.strings != rhs.strings {
            return false
        }
        return true
    }

    final class State: ComponentState {
        private var disposable: Disposable?
        private(set) var videoFile: TelegramMediaFile?

        fileprivate let playButtonAnimation = ActionSlot<Void>()
        private var didPlayAnimation = false

        init(context: AccountContext, postUrl: String) {
            super.init()

            self.disposable = (context.sharedContext.resolveUrl(context: context, peerId: nil, url: postUrl, skipUrlAuth: true)
            |> take(1)
            |> mapToSignal { resolved -> Signal<EngineMessage?, NoError> in
                guard case let .channelMessage(_, messageId, _) = resolved else {
                    return .single(nil)
                }
                return context.engine.messages.getMessagesLoadIfNecessary([messageId])
                |> map { result -> EngineMessage? in
                    if case let .result(messages) = result {
                        return messages.first.map(EngineMessage.init)
                    }
                    return nil
                }
                |> `catch` { _ -> Signal<EngineMessage?, NoError> in
                    return .single(nil)
                }
                |> filter { $0 != nil }
                |> take(1)
            }
            |> deliverOnMainQueue).startStrict(next: { [weak self] message in
                guard let self, let message else {
                    return
                }
                for media in message.media {
                    if let file = media as? TelegramMediaFile, file.isVideo {
                        self.videoFile = file
                        break
                    }
                }
                self.updated(transition: .easeInOut(duration: 0.25))
            })
        }

        deinit {
            self.disposable?.dispose()
        }

        func playAnimationIfNeeded() {
            if !self.didPlayAnimation {
                self.didPlayAnimation = true
                self.playButtonAnimation.invoke(Void())
            }
        }
    }

    func makeState() -> State {
        return State(context: self.context, postUrl: self.postUrl)
    }

    static var body: Body {
        let background = Child(PremiumGradientBackgroundComponent.self)
        let demo = Child(PhoneDemoComponent.self)
        let closeButton = Child(GlassBarButtonComponent.self)
        let legacyCloseButton = Child(Button.self)
        let title = Child(MultilineTextComponent.self)
        let text = Child(BalancedTextComponent.self)
        let button = Child(ButtonComponent.self)
        let openPostButton = Child(PlainButtonComponent.self)

        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let theme = environment.theme
            let state = context.state

            let width = context.availableSize.width
            let sideInset: CGFloat = 30.0
            let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled

            let background = background.update(
                component: PremiumGradientBackgroundComponent(colors: usageExampleGradientColors),
                availableSize: CGSize(width: width, height: width),
                transition: .immediate
            )
            context.add(background
                .position(CGPoint(x: width / 2.0, y: background.size.height / 2.0))
            )

            let demo = demo.update(
                component: PhoneDemoComponent(
                    context: component.context,
                    position: component.phoneArea == .bottom ? .bottom : .top,
                    model: .iPhone18ProMax,
                    videoFile: state.videoFile,
                    decoration: .none,
                    videoRendering: .decodedAtDisplaySize
                ),
                environment: { DemoPageEnvironment(isDisplaying: true, isCentral: true, position: 0.0) },
                availableSize: CGSize(width: width, height: width),
                transition: context.transition
            )
            context.add(demo
                .position(CGPoint(x: width / 2.0, y: demo.size.height / 2.0))
            )

            if isLegacyDesign {
                let legacyCloseButton = legacyCloseButton.update(
                    component: Button(
                        content: AnyComponent(ZStack([
                            AnyComponentWithIdentity(id: "background", component: AnyComponent(
                                BlurredBackgroundComponent(color: UIColor(rgb: 0xbbbbbb, alpha: 0.22))
                            )),
                            AnyComponentWithIdentity(id: "icon", component: AnyComponent(
                                Image(image: usageExampleLegacyCloseImage)
                            ))
                        ])),
                        action: {
                            component.dismiss()
                        }
                    ),
                    availableSize: CGSize(width: 30.0, height: 30.0),
                    transition: .immediate
                )
                context.add(legacyCloseButton
                    .position(CGPoint(x: width - environment.safeInsets.left - legacyCloseButton.size.width, y: 28.0))
                    .clipsToBounds(true)
                    .cornerRadius(15.0)
                )
            } else {
                let closeButton = closeButton.update(
                    component: GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: UIColor(rgb: 0x3a3a3c),
                        isDark: true,
                        state: .tintedGlass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                            BundleIconComponent(
                                name: "Navigation/Close",
                                tintColor: .white
                            )
                        )),
                        action: { _ in
                            component.dismiss()
                        }
                    ),
                    availableSize: CGSize(width: 44.0, height: 44.0),
                    transition: .immediate
                )
                context.add(closeButton
                    .position(CGPoint(x: 16.0 + closeButton.size.width / 2.0, y: 16.0 + closeButton.size.height / 2.0))
                )
            }

            var contentHeight = width + 28.0

            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.bold(24.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 2
                ),
                availableSize: CGSize(width: width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: width / 2.0, y: contentHeight + title.size.height / 2.0))
            )
            contentHeight += title.size.height + 10.0

            let text = text.update(
                component: BalancedTextComponent(
                    text: .plain(NSAttributedString(string: component.text, font: Font.regular(16.0), textColor: theme.list.itemSecondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 8,
                    lineSpacing: 0.15
                ),
                availableSize: CGSize(width: width - sideInset * 2.0, height: .greatestFiniteMagnitude),
                transition: .immediate
            )
            context.add(text
                .position(CGPoint(x: width / 2.0, y: contentHeight + text.size.height / 2.0))
                .appear(.default(alpha: true))
            )
            contentHeight += text.size.height + 28.0

            var buttonTitle: [AnyComponentWithIdentity<Empty>] = []
            buttonTitle.append(AnyComponentWithIdentity(id: 0, component: AnyComponent(LottieComponent(
                content: LottieComponent.AppBundleContent(name: "anim_ok"),
                color: theme.list.itemCheckColors.foregroundColor,
                startingPosition: .begin,
                size: CGSize(width: 28.0, height: 28.0),
                playOnce: state.playButtonAnimation
            ))))
            buttonTitle.append(AnyComponentWithIdentity(id: 1, component: AnyComponent(ButtonTextContentComponent(
                text: component.strings.understood,
                badge: 0,
                textColor: theme.list.itemCheckColors.foregroundColor,
                badgeBackground: theme.list.itemCheckColors.foregroundColor,
                badgeForeground: theme.list.itemCheckColors.fillColor
            ))))
            let button = button.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9),
                        cornerRadius: isLegacyDesign ? 10.0 : 26.0
                    ),
                    content: AnyComponentWithIdentity(
                        id: AnyHashable(0),
                        component: AnyComponent(HStack(buttonTitle, spacing: 2.0))
                    ),
                    action: {
                        component.dismiss()
                    }
                ),
                availableSize: CGSize(width: width - (isLegacyDesign ? 16.0 : sideInset) * 2.0, height: isLegacyDesign ? 50.0 : 52.0),
                transition: .immediate
            )
            context.add(button
                .position(CGPoint(x: width / 2.0, y: contentHeight + button.size.height / 2.0))
            )
            contentHeight += button.size.height + 8.0

            let openPostButton = openPostButton.update(
                component: PlainButtonComponent(
                    content: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: component.strings.openPost, font: Font.regular(15.0), textColor: theme.list.itemAccentColor))
                    )),
                    minSize: CGSize(width: 0.0, height: 44.0),
                    contentInsets: UIEdgeInsets(top: 0.0, left: 16.0, bottom: 0.0, right: 16.0),
                    action: {
                        component.dismiss()
                        component.openPost()
                    }
                ),
                availableSize: CGSize(width: width - sideInset * 2.0, height: 44.0),
                transition: .immediate
            )
            context.add(openPostButton
                .position(CGPoint(x: width / 2.0, y: contentHeight + openPostButton.size.height / 2.0))
            )
            contentHeight += openPostButton.size.height + max(environment.safeInsets.bottom, 12.0) + 4.0

            state.playAnimationIfNeeded()

            return CGSize(width: width, height: contentHeight)
        }
    }
}

private final class UsageExampleSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let title: String
    let text: String
    let postUrl: String
    let phoneArea: PatchgramUsageExampleScreen.PhoneArea
    let strings: PatchgramUsageExampleScreenStrings
    let openPost: () -> Void

    init(context: AccountContext, title: String, text: String, postUrl: String, phoneArea: PatchgramUsageExampleScreen.PhoneArea, strings: PatchgramUsageExampleScreenStrings, openPost: @escaping () -> Void) {
        self.context = context
        self.title = title
        self.text = text
        self.postUrl = postUrl
        self.phoneArea = phoneArea
        self.strings = strings
        self.openPost = openPost
    }

    static func ==(lhs: UsageExampleSheetComponent, rhs: UsageExampleSheetComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.title != rhs.title || lhs.text != rhs.text || lhs.postUrl != rhs.postUrl || lhs.phoneArea != rhs.phoneArea || lhs.strings != rhs.strings {
            return false
        }
        return true
    }

    static var body: Body {
        let sheet = Child(SheetComponent<(EnvironmentType)>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)

        return { context in
            let environment = context.environment[EnvironmentType.self]
            let controller = environment.controller

            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }

            let sheet = sheet.update(
                component: SheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(UsageExampleSheetContent(
                        context: context.component.context,
                        title: context.component.title,
                        text: context.component.text,
                        postUrl: context.component.postUrl,
                        phoneArea: context.component.phoneArea,
                        strings: context.component.strings,
                        openPost: context.component.openPost,
                        dismiss: {
                            dismiss(true)
                        }
                    )),
                    style: .glass,
                    backgroundColor: .color(environment.theme.actionSheet.opaqueItemBackgroundColor),
                    followContentSizeChanges: true,
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    SheetComponentEnvironment(
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        hasInputHeight: !environment.inputHeight.isZero,
                        regularMetricsSize: nil,
                        dismiss: dismiss
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )

            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            return context.availableSize
        }
    }
}

public final class PatchgramUsageExampleScreen: ViewControllerComponentContainer {
    /// Which part of the phone the sheet shows, and so which part of the screen the post's video must record: the
    /// top (status bar, chat header) or the bottom (message field, keyboard, panels). Video requirements for both:
    /// docs/patchgram-usage-example-videos.md.
    public enum PhoneArea: Equatable {
        case top
        case bottom
    }

    public init(context: AccountContext, title: String, text: String, postUrl: String, phoneArea: PhoneArea = .top, strings: PatchgramUsageExampleScreenStrings, openPost: @escaping () -> Void) {
        super.init(context: context, component: UsageExampleSheetComponent(context: context, title: title, text: text, postUrl: postUrl, phoneArea: phoneArea, strings: strings, openPost: openPost), navigationBarAppearance: .none, theme: .default)

        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        self.navigationPresentation = .flatModal
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

