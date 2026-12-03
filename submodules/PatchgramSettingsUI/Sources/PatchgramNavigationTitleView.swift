import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import ItemListUI
import PatchgramDesignCore

// The hero may leave the list's loaded range after scrolling away. Keep the last measured
// visibility after that first measurement; before the first layout the bar is transparent.
struct PatchgramHeroNavigationState {
    private(set) var alpha: CGFloat = 0.0
    private var hasMeasuredHero = false

    mutating func update(titleMaxY: CGFloat?, navigationBottom: CGFloat) {
        guard let titleMaxY else {
            if self.hasMeasuredHero { self.alpha = 1.0 }
            return
        }
        self.hasMeasuredHero = true
        self.alpha = max(0.0, min(1.0, (navigationBottom - titleMaxY) / 20.0))
    }
}

// A navigation-bar title that a screen fades in itself, for the Patchgram screens whose real title
// is a `PatchgramLogoItem` at the top of the list: as that title scrolls under the bar, this one
// takes its place, the way Telegram Premium's does.
//
// The navigation bar owns the outer title view's alpha during layout and push/pop transitions.
// Fade the inner text instead, so those transitions preserve the screen's scroll-driven opacity.
// Its font and colour are the bar's own, so the swap is invisible.
final class PatchgramNavigationTitleView: UIView, NavigationBarTitleView {
    private let titleNode: ImmediateTextNode
    private var title: String
    private var validLayout: CGSize?

    var requestUpdate: ((ContainedViewLayoutTransition) -> Void)?

    init(title: String, theme: PresentationTheme) {
        self.titleNode = ImmediateTextNode()
        self.titleNode.displaysAsynchronously = false
        self.titleNode.maximumNumberOfLines = 1
        self.titleNode.isOpaque = false
        self.title = title

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.addSubnode(self.titleNode)

        self.titleNode.alpha = 0.0
        self.update(theme: theme)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTitleAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(node: self.titleNode, alpha: alpha, beginWithCurrentState: true)
    }

    func update(theme: PresentationTheme) {
        self.titleNode.attributedText = NSAttributedString(string: self.title, font: Font.with(size: 17.0, design: .regular, weight: .semibold, traits: [.monospacedNumbers]), textColor: theme.rootController.navigationBar.primaryTextColor)
        if let size = self.validLayout {
            let _ = self.updateLayout(availableSize: size, transition: .immediate)
        }
    }

    func animateLayoutTransition() {
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        if let size = self.validLayout {
            let _ = self.updateLayout(availableSize: size, transition: .immediate)
        }
    }

    func updateLayout(availableSize: CGSize, transition: ContainedViewLayoutTransition) -> CGSize {
        self.validLayout = availableSize

        let titleSize = self.titleNode.updateLayout(availableSize)
        self.titleNode.frame = CGRect(origin: CGPoint(), size: titleSize)

        // Report the text's own size and nothing more. The bar places a title view exactly as it
        // places its own title node — centred in the screen horizontally, and in the bar's content
        // band vertically — but both centrings are computed from the size returned here. A width of
        // the whole room offered makes the horizontal one collapse into "shove it clear of the back
        // button"; a height of the whole band leaves the text sitting at the band's top edge, above
        // the line every other title sits on.
        return titleSize
    }
}

// The legacy bar owns an opaque background, unlike the modern glass implementation. Its
// visibility must follow the same hero threshold as the title instead of appearing at push time.
func patchgramInstallHeroNavigation(controller: ItemListController, titleView: PatchgramNavigationTitleView? = nil) {
    var state = PatchgramHeroNavigationState()
    titleView?.updateTitleAlpha(0.0, transition: .immediate)
    if PatchgramDesign.isLegacyDesignEnabled {
        controller.navigationBar?.setBackdropAlpha(0.0, transition: .immediate)
    }
    controller.contentOffsetChanged = { [weak controller, weak titleView] _, _ in
        guard let controller else { return }
        var titleMaxY: CGFloat?
        controller.forEachItemNode { itemNode in
            guard let itemNode = itemNode as? PatchgramLogoItemNode else { return }
            titleMaxY = itemNode.convert(itemNode.titleFrame, to: controller.displayNode).maxY
        }
        state.update(titleMaxY: titleMaxY, navigationBottom: controller.listInsets.top)
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.18, curve: .easeInOut)
        titleView?.updateTitleAlpha(state.alpha, transition: transition)
        if PatchgramDesign.isLegacyDesignEnabled {
            controller.navigationBar?.setBackdropAlpha(state.alpha, transition: transition)
        }
    }
}
