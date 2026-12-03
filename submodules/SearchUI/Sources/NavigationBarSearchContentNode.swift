import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import SearchBarNode
import GlassBackgroundComponent
import ComponentFlow
import ComponentDisplayAdapters
import AppBundle
import ActivityIndicator
import PatchgramDesignCore

private let searchBarFont = Font.regular(17.0)
// 54/10/36 are the Telegram 12.0 metrics; 60/16/44 the Liquid Glass ones. Old Design switches
// without a relaunch, so these are read on every use: a global `let` is initialized once, on first
// access, and kept the design that was on then (the Old Design search field stayed 60pt tall).
public var navigationBarSearchContentHeight: CGFloat {
    return PatchgramDesign.isLegacyDesignEnabled ? 54.0 : 60.0
}
var navigationBarSearchFieldPadding: CGFloat {
    return PatchgramDesign.isLegacyDesignEnabled ? 10.0 : 16.0
}
public var navigationBarSearchFieldHeight: CGFloat {
    return PatchgramDesign.isLegacyDesignEnabled ? 36.0 : 44.0
}

public class NavigationBarSearchContentNode: NavigationBarContentNode {
    private struct Params: Equatable {
        let size: CGSize
        let leftInset: CGFloat
        let rightInset: CGFloat
        
        init(size: CGSize, leftInset: CGFloat, rightInset: CGFloat) {
            self.size = size
            self.leftInset = leftInset
            self.rightInset = rightInset
        }
    }
    
    public var theme: PresentationTheme?
    public var placeholder: String
    public var compactPlaceholder: String
    public let hasOwnGlassContainer: Bool
    private let inline: Bool

    // Patchgram: a colour that replaces both the plate's fill and the shade behind it. Set by the
    // chat list header, which knows about the fork's switches; this module does not.
    public var patchgramFlatBackgroundColor: UIColor?
    /// Foreground for a flat search field when a modal's list background differs from the
    /// app's navigation-bar material (for example after changing light/dark appearance).
    public var patchgramFlatControlColor: UIColor?
    private var displayGlassBackgroundWhenInactive: Bool
    private var alignPlaceholderToLeftWhenInactive: Bool
    
    public let placeholderNode: SearchBarPlaceholderNode
    public var placeholderHeight: CGFloat?
    private var disabledOverlay: ASDisplayNode?
    
    public var expansionProgress: CGFloat = 1.0

    private var validLayout: (CGSize, CGFloat, CGFloat)?
    
    public init(theme: PresentationTheme, placeholder: String, compactPlaceholder: String? = nil, inline: Bool = false, displayGlassBackgroundWhenInactive: Bool = false, alignPlaceholderToLeftWhenInactive: Bool = false, hasOwnGlassContainer: Bool = true, activate: @escaping () -> Void) {
        self.theme = theme
        self.placeholder = placeholder
        self.compactPlaceholder = compactPlaceholder ?? placeholder
        self.hasOwnGlassContainer = hasOwnGlassContainer
        self.inline = inline
        self.displayGlassBackgroundWhenInactive = displayGlassBackgroundWhenInactive
        self.alignPlaceholderToLeftWhenInactive = alignPlaceholderToLeftWhenInactive
        
        self.placeholderNode = SearchBarPlaceholderNode(fieldStyle: .glass, hasOwnGlassContainer: hasOwnGlassContainer)
        self.placeholderNode.labelNode.displaysAsynchronously = false
        
        super.init()
        
        self.placeholderNode.isAccessibilityElement = true
        self.placeholderNode.accessibilityLabel = placeholder
        self.placeholderNode.accessibilityTraits = .button
        
        self.addSubnode(self.placeholderNode)
        self.placeholderNode.activate = activate
        
        //self.backgroundColor = .red
    }
    
    public func updateThemeAndPlaceholder(theme: PresentationTheme, placeholder: String, compactPlaceholder: String? = nil, displayGlassBackgroundWhenInactive: Bool? = nil, alignPlaceholderToLeftWhenInactive: Bool? = nil) {
        self.theme = theme
        self.placeholder = placeholder
        self.compactPlaceholder = compactPlaceholder ?? placeholder
        if let displayGlassBackgroundWhenInactive {
            self.displayGlassBackgroundWhenInactive = displayGlassBackgroundWhenInactive
        }
        if let alignPlaceholderToLeftWhenInactive {
            self.alignPlaceholderToLeftWhenInactive = alignPlaceholderToLeftWhenInactive
        }
        self.placeholderNode.accessibilityLabel = placeholder
        if let disabledOverlay = self.disabledOverlay {
            disabledOverlay.backgroundColor = theme.rootController.navigationBar.opaqueBackgroundColor.withAlphaComponent(0.5)
        }
        if let validLayout = self.validLayout {
            self.updatePlaceholder(self.expansionProgress, size: validLayout.0, leftInset: validLayout.1, rightInset: validLayout.2, transition: .immediate)
        }
    }
    
    public func updateListVisibleContentOffset(_ offset: ListViewVisibleContentOffset, transition: ContainedViewLayoutTransition = .immediate) {
        var progress: CGFloat = 0.0
        switch offset {
            case let .known(offset):
                progress = max(0.0, (self.nominalHeight - offset)) / self.nominalHeight
            case .none:
                progress = 1.0
            default:
                break
        }
        self.updateExpansionProgress(progress, animated: transition.isAnimated)
    }
    
    public func updateGridVisibleContentOffset(_ offset: GridNodeVisibleContentOffset) {
        var progress: CGFloat = 0.0
        switch offset {
            case let .known(offset):
                progress = max(0.0, (self.nominalHeight - offset)) / self.nominalHeight
            case .none:
                progress = 1.0
            default:
                break
        }
        self.updateExpansionProgress(progress)
    }
    
    public func updateExpansionProgress(_ progress: CGFloat, animated: Bool = false) {
        let newProgress = max(0.0, min(10.0, progress))
        if abs(newProgress - self.expansionProgress) > 0.0001 {
            self.expansionProgress = newProgress
        
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.3, curve: ContainedViewLayoutTransitionCurve.slide) : .immediate
            if let validLayout = self.validLayout, animated {
                self.updatePlaceholder(self.expansionProgress, size: validLayout.0, leftInset: validLayout.1, rightInset: validLayout.2, transition: transition)
            }
            self.requestContainerLayout(transition)
        }
    }
    
    public func setIsEnabled(_ enabled: Bool, animated: Bool = false) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
        transition.updateAlpha(node: self.placeholderNode, alpha: enabled ? 1.0 : 0.6)
        self.placeholderNode.isUserInteractionEnabled = enabled
    }
    
    private func updatePlaceholder(_ progress: CGFloat, size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) {
        let padding: CGFloat = navigationBarSearchFieldPadding
        let baseWidth = size.width - padding * 2.0 - leftInset - rightInset

        let fieldHeight: CGFloat = navigationBarSearchFieldHeight
        let fraction = fieldHeight / self.nominalHeight
        let fullFraction = navigationBarSearchContentHeight / self.nominalHeight
        
        let fromLow: CGFloat = fullFraction - fraction
        let toLow: CGFloat = 0.0
        let fromHigh: CGFloat = fullFraction
        let toHigh: CGFloat = 1.0
        var visibleProgress: CGFloat = toLow + (self.expansionProgress - fromLow) * (toHigh - toLow) / (fromHigh - fromLow)
        visibleProgress = max(0.0, min(1.0, visibleProgress))
        
        let textColor = self.theme?.rootController.navigationSearchBar.inputPlaceholderTextColor ?? UIColor(rgb: 0x8e8e93)
        var fillColor = self.theme?.rootController.navigationSearchBar.inputFillColor ?? .clear
        if self.inline, let theme = self.theme, fillColor.distance(to: theme.list.blocksBackgroundColor) < 100 {
            fillColor = fillColor.withMultipliedBrightnessBy(0.8)
        }
        
        var backgroundColor: UIColor
        if self.displayGlassBackgroundWhenInactive {
            backgroundColor = self.theme?.rootController.navigationBar.opaqueBackgroundColor ?? .clear
        } else {
            backgroundColor = self.theme?.chatList.regularSearchBarColor ?? .clear
        }
        if let patchgramFlatBackgroundColor = self.patchgramFlatBackgroundColor {
            fillColor = patchgramFlatBackgroundColor
            backgroundColor = patchgramFlatBackgroundColor
        }
        let controlColor = self.patchgramFlatControlColor ?? self.theme?.chat.inputPanel.panelControlColor ?? .black
        
        let placeholderString = NSAttributedString(string: self.placeholder, font: searchBarFont, textColor: textColor)
        let compactPlaceholderString = NSAttributedString(string: self.compactPlaceholder, font: searchBarFont, textColor: textColor)
        
        let searchBarHeight = self.placeholderNode.updateLayout(placeholderString: placeholderString, compactPlaceholderString: compactPlaceholderString, constrainedSize: CGSize(width: baseWidth, height: fieldHeight), expansionProgress: visibleProgress, iconColor: textColor, foregroundColor: fillColor, backgroundColor: backgroundColor, controlColor: controlColor, displayGlassBackgroundWhenInactive: self.displayGlassBackgroundWhenInactive, alignPlaceholderToLeftWhenInactive: self.alignPlaceholderToLeftWhenInactive, transition: transition)
        
        let searchBarFrame = CGRect(origin: CGPoint(x: padding + leftInset, y: size.height + (1.0 - visibleProgress) * fieldHeight - 8.0 - fieldHeight), size: CGSize(width: baseWidth, height: fieldHeight))
        transition.updateFrame(node: self.placeholderNode, frame: searchBarFrame)
        
        self.placeholderHeight = searchBarHeight
        if let disabledOverlay = self.disabledOverlay {
            var disabledOverlayFrame = self.placeholderNode.frame
            disabledOverlayFrame.size.height = searchBarHeight
            transition.updateFrame(node: disabledOverlay, frame: disabledOverlayFrame)
        }
    }
    
    override public func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGSize {
        self.validLayout = (size, leftInset, rightInset)
        
        self.updatePlaceholder(self.expansionProgress, size: size, leftInset: leftInset, rightInset: rightInset, transition: transition)
        
        return size
    }
    
    override public var height: CGFloat {
        return self.nominalHeight * self.expansionProgress
    }
    
    override public var clippedHeight: CGFloat {
        return self.nominalHeight * min(1.0, self.expansionProgress)
    }
    
    override public var nominalHeight: CGFloat {
        return navigationBarSearchContentHeight
    }
    
    override public var mode: NavigationBarContentMode {
        return .expansion
    }
}
