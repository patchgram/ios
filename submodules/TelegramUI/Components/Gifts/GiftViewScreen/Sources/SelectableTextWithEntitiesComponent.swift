import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import AccountContext
import TextSelectionNode
import MultilineTextWithEntitiesComponent
import Pasteboard
import UndoUI
import TranslateUI

/// A `MultilineTextWithEntitiesComponent` that can be selected with a long press, so a part of the text
/// can be copied (shared, looked up, translated) the way message text can.
///
/// The selection node has to sit on top of the text to receive the long press, which would otherwise
/// swallow every touch the text itself needs: the view's `hitTest` therefore hands a point back to the
/// text as long as no selection is active and the point is on something the text handles on its own —
/// a tappable entity, or an unrevealed spoiler.
final class SelectableTextWithEntitiesComponent: Component {
    /// How far outside the text the selection knobs reach; they are drawn above the first line and
    /// below the last one, so the view has to accept touches beyond its own bounds to let them be
    /// grabbed. It never consumes a touch it has no use for (see `hitTest`).
    private static let knobTouchInset: CGFloat = 16.0

    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let text: NSAttributedString
    let horizontalAlignment: NSTextAlignment
    let insets: UIEdgeInsets
    let maxWidth: CGFloat?
    let spoilerColor: UIColor
    let highlightColor: UIColor?
    let highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)?
    let tapAction: (([NSAttributedString.Key: Any], Int) -> Void)?
    let getController: () -> ViewController?

    init(
        context: AccountContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        text: NSAttributedString,
        horizontalAlignment: NSTextAlignment = .natural,
        insets: UIEdgeInsets = UIEdgeInsets(),
        maxWidth: CGFloat? = nil,
        spoilerColor: UIColor = .black,
        highlightColor: UIColor? = nil,
        highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)? = nil,
        tapAction: (([NSAttributedString.Key: Any], Int) -> Void)? = nil,
        getController: @escaping () -> ViewController?
    ) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.text = text
        self.horizontalAlignment = horizontalAlignment
        self.insets = insets
        self.maxWidth = maxWidth
        self.spoilerColor = spoilerColor
        self.highlightColor = highlightColor
        self.highlightAction = highlightAction
        self.tapAction = tapAction
        self.getController = getController
    }

    static func ==(lhs: SelectableTextWithEntitiesComponent, rhs: SelectableTextWithEntitiesComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if !lhs.text.isEqual(to: rhs.text) {
            return false
        }
        if lhs.horizontalAlignment != rhs.horizontalAlignment {
            return false
        }
        if lhs.insets != rhs.insets {
            return false
        }
        if lhs.maxWidth != rhs.maxWidth {
            return false
        }
        if !lhs.spoilerColor.isEqual(rhs.spoilerColor) {
            return false
        }
        if let lhsHighlightColor = lhs.highlightColor, let rhsHighlightColor = rhs.highlightColor {
            if !lhsHighlightColor.isEqual(rhsHighlightColor) {
                return false
            }
        } else if (lhs.highlightColor != nil) != (rhs.highlightColor != nil) {
            return false
        }
        return true
    }

    /// A scroll view that never scrolls: `TextSelectionNode` walks up the view tree for the nearest
    /// enclosing scroll view and scrolls it to follow a knob being dragged. Here that would be the
    /// sheet's own scroll view, whose content offset doubles as its dismissal gesture — one
    /// programmatic scroll and `SheetComponent` closes the screen outright, mid-selection. Being a
    /// scroll view is what ends that search here, and the scroll itself is dropped: the caption is
    /// laid out in full, so there is never anything to scroll into view.
    final class View: UIScrollView {
        private let textView: MultilineTextWithEntitiesComponent.View
        private var textSelectionNode: TextSelectionNode?

        private var component: SelectableTextWithEntitiesComponent?

        override init(frame: CGRect) {
            self.textView = MultilineTextWithEntitiesComponent.View(frame: CGRect())

            super.init(frame: frame)

            self.isScrollEnabled = false
            self.clipsToBounds = false
            self.showsVerticalScrollIndicator = false
            self.showsHorizontalScrollIndicator = false
            self.delaysContentTouches = false
            self.canCancelContentTouches = false
            self.contentInsetAdjustmentBehavior = .never

            self.addSubview(self.textView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            let inset = SelectableTextWithEntitiesComponent.knobTouchInset
            return self.bounds.insetBy(dx: -inset, dy: -inset).contains(point)
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if self.isHidden || self.alpha < 0.01 || !self.isUserInteractionEnabled {
                return nil
            }
            if !self.point(inside: point, with: event) {
                return nil
            }

            if let textSelectionNode = self.textSelectionNode, textSelectionNode.getSelection() == nil {
                let textPoint = self.convert(point, to: self.textView)
                if let result = self.textView.hitTest(textPoint, with: event), result !== self.textView {
                    if result !== self.textView.textNode.view {
                        // An unrevealed spoiler: it accepts touches only over its own rects.
                        return result
                    }
                    // An entity the text itself acts on — a peer mention, say. Everything the text
                    // does not handle stays selectable, links in a caption included.
                    if let highlightAction = self.component?.highlightAction, let (_, attributes) = self.textView.attributes(at: textPoint), highlightAction(attributes) != nil {
                        return result
                    }
                }
            }

            let result = super.hitTest(point, with: event)
            if result === self {
                // The expanded `point(inside:)` above is there for the knobs only — never swallow a
                // touch that belongs to whatever is laid out around the text.
                return nil
            }
            return result
        }

        func update(component: SelectableTextWithEntitiesComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let previousComponent = self.component
            self.component = component

            let size = self.textView.update(
                component: MultilineTextWithEntitiesComponent(
                    context: component.context,
                    animationCache: component.context.animationCache,
                    animationRenderer: component.context.animationRenderer,
                    placeholderColor: component.theme.list.mediaPlaceholderColor,
                    text: .plain(component.text),
                    horizontalAlignment: component.horizontalAlignment,
                    maximumNumberOfLines: 0,
                    insets: component.insets,
                    spoilerColor: component.spoilerColor,
                    highlightColor: component.highlightColor,
                    handleSpoilers: true,
                    maxWidth: component.maxWidth,
                    highlightAction: component.highlightAction,
                    tapAction: component.tapAction
                ),
                availableSize: availableSize,
                transition: transition
            )
            self.textView.frame = CGRect(origin: CGPoint(), size: size)
            self.contentSize = size

            if let textSelectionNode = self.textSelectionNode, previousComponent?.theme !== component.theme {
                self.textSelectionNode = nil
                textSelectionNode.highlightAreaNode.view.removeFromSuperview()
                textSelectionNode.view.removeFromSuperview()
            }

            let textSelectionNode: TextSelectionNode
            if let current = self.textSelectionNode {
                textSelectionNode = current

                // Compared as plain strings: the attributed text is rebuilt on every layout pass and
                // its custom-emoji attributes are fresh instances each time, so full equality would
                // drop a selection the user is in the middle of making.
                if let previousComponent, previousComponent.text.string != component.text.string {
                    textSelectionNode.cancelSelection()
                }
            } else {
                textSelectionNode = TextSelectionNode(
                    theme: TextSelectionTheme(
                        selection: component.theme.list.itemAccentColor.withMultipliedAlpha(0.2),
                        knob: component.theme.list.itemAccentColor,
                        isDark: component.theme.overallDarkAppearance
                    ),
                    strings: component.strings,
                    textNodeOrView: .node(self.textView.textNode),
                    updateIsActive: { _ in
                    },
                    present: { [weak self] c, a in
                        self?.component?.getController()?.presentInGlobalOverlay(c, with: a)
                    },
                    rootView: { [weak self] in
                        return self?.component?.getController()?.displayNode.view
                    },
                    performAction: { [weak self] text, action in
                        self?.performTextSelectionAction(text: text, action: action)
                    }
                )
                self.textSelectionNode = textSelectionNode

                self.insertSubview(textSelectionNode.highlightAreaNode.view, at: 0)
                self.addSubview(textSelectionNode.view)
            }

            let selectionFrame = CGRect(origin: CGPoint(), size: size)
            textSelectionNode.frame = selectionFrame
            textSelectionNode.highlightAreaNode.frame = selectionFrame
            textSelectionNode.updateLayout()

            return size
        }

        private func performTextSelectionAction(text: NSAttributedString, action: TextSelectionAction) {
            guard let component = self.component, let controller = component.getController() else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            switch action {
            case .copy:
                storeAttributedTextInPasteboard(text)

                controller.present(
                    UndoOverlayController(
                        presentationData: presentationData,
                        content: .copy(text: presentationData.strings.Conversation_TextCopied),
                        position: .bottom,
                        action: { _ in return true }
                    ),
                    in: .current
                )
            case .share:
                let shareController = context.sharedContext.makeShareScreen(
                    context: context,
                    params: ShareControllerParams(subject: .text(text.string), externalShare: true)
                )
                controller.present(shareController, in: .window(.root))
            case .lookup:
                let referenceController = UIReferenceLibraryViewController(term: text.string)
                if let window = controller.view.window {
                    referenceController.popoverPresentationController?.sourceView = window
                    referenceController.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
                    window.rootViewController?.present(referenceController, animated: true)
                }
            case .translate:
                let _ = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self] sharedData in
                    guard let self, let component = self.component, let controller = component.getController() else {
                        return
                    }

                    let translationSettings: TranslationSettings
                    if let current = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) {
                        translationSettings = current
                    } else {
                        translationSettings = TranslationSettings.defaultSettings
                    }

                    let (_, language) = canTranslateText(context: context, text: text.string, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages)

                    let _ = ApplicationSpecificNotice.incrementTranslationSuggestion(accountManager: context.sharedContext.accountManager, timestamp: Int32(Date().timeIntervalSince1970)).start()

                    Task { @MainActor [weak controller] in
                        let translateController = await context.sharedContext.makeTextProcessingScreen(
                            context: context,
                            theme: nil,
                            mode: .translate(fromLanguage: language, applyResult: nil),
                            inputText: .plain(text: text.string, entities: []),
                            copyResult: { [weak controller] result in
                                if case let .plain(resultText, resultEntities) = result {
                                    storeMessageTextInPasteboard(resultText, entities: resultEntities)
                                }
                                controller?.present(
                                    UndoOverlayController(
                                        presentationData: presentationData,
                                        content: .copy(text: presentationData.strings.Conversation_TextCopied),
                                        position: .bottom,
                                        action: { _ in return true }
                                    ),
                                    in: .current
                                )
                            },
                            translateChat: nil
                        )
                        controller?.present(translateController, in: .window(.root))
                    }
                })
            case .speak, .quote, .toggleHiddenInShot:
                break
            }
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
