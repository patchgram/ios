import Foundation
import UIKit
import AsyncDisplayKit
import ContextUI
import TelegramPresentationData
import Display
import ComponentFlow
import ComponentDisplayAdapters
import GlassBackgroundComponent
import PatchgramDesignCore
import PeerInfoPaneNode

private func patchgramProfileNavigationGlassTint(isDark: Bool, nativeColor: UIColor) -> GlassBackgroundView.TintColor {
    if #available(iOS 26.0, *) {
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: nativeColor))
    } else {
        // Native Liquid Glass resolves its appearance from the live background. The legacy renderer
        // needs the contrasting surface supplied explicitly whenever the profile foreground flips.
        let color = isDark ? UIColor(white: 0.0, alpha: 0.46) : UIColor(white: 1.0, alpha: 0.58)
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
    }
}

private func patchgramProfileNavigationPanelTint(isDark: Bool) -> GlassBackgroundView.TintColor {
    if #available(iOS 26.0, *) {
        return GlassBackgroundView.TintColor(kind: .panel)
    } else {
        let color = isDark ? UIColor(white: 0.0, alpha: 0.46) : UIColor(white: 1.0, alpha: 0.58)
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
    }
}

struct PeerInfoHeaderNavigationButtonSpec: Hashable {
    let key: PeerInfoHeaderNavigationButtonKey
    let isForExpandedView: Bool
}

final class PeerInfoHeaderNavigationButtonContainerNode: SparseNode {
    private var presentationData: PresentationData?
    
    private var backgroundContainer: GlassBackgroundContainerView
    let leftButtonsBackground: GlassContextExtractableContainer
    private(set) var rightButtonsBackground: GlassContextExtractableContainer
    private let leftButtonsContainer: UIView
    private let rightButtonsContainer: UIView
    
    private(set) var leftButtonNodes: [PeerInfoHeaderNavigationButtonSpec: PeerInfoHeaderNavigationButton] = [:]
    private(set) var rightButtonNodes: [PeerInfoHeaderNavigationButtonSpec: PeerInfoHeaderNavigationButton] = [:]
    
    private var legacyLeftButtonNodes: [PeerInfoHeaderNavigationButtonKey: PeerInfoHeaderNavigationButton] = [:]
    private var legacyRightButtonNodes: [PeerInfoHeaderNavigationButtonKey: PeerInfoHeaderNavigationButton] = [:]
    private var legacyCanBeExpanded = false

    private var currentLeftButtons: [PeerInfoHeaderNavigationButtonSpec] = []
    private var currentRightButtons: [PeerInfoHeaderNavigationButtonSpec] = []
    
    private var backgroundContentColor: UIColor = .clear
    private var isOverColoredContents: Bool = false
    private var contentsColor: UIColor = .white
    
    var performAction: ((PeerInfoHeaderNavigationButtonKey, ContextReferenceContentNode?, ContextGesture?) -> Void)?
    
    override init() {
        self.backgroundContainer = GlassBackgroundContainerView()
        self.leftButtonsBackground = GlassContextExtractableContainer()
        self.rightButtonsBackground = GlassContextExtractableContainer()
        
        self.leftButtonsContainer = UIView()
        self.rightButtonsContainer = UIView()
        // The clip is there so buttons slide in and out of the glass capsule around the group. Old Design
        // has no such capsule, and each button carries its own backdrop instead — one that is deliberately
        // 12pt wider than the button on each side, so a clip this tight shears its edge off.
        self.leftButtonsContainer.clipsToBounds = !PatchgramDesign.isLegacyDesignEnabled
        self.rightButtonsContainer.clipsToBounds = !PatchgramDesign.isLegacyDesignEnabled
        
        super.init()
        
        self.backgroundContainer.isHidden = PatchgramDesign.isLegacyDesignEnabled
        self.view.addSubview(self.backgroundContainer)
        self.backgroundContainer.contentView.addSubview(self.leftButtonsBackground)
        self.backgroundContainer.contentView.addSubview(self.rightButtonsBackground)
        
        self.leftButtonsBackground.contentView.addSubview(self.leftButtonsContainer)
        self.rightButtonsBackground.contentView.addSubview(self.rightButtonsContainer)
    }
    
    func updateContentsColor(backgroundContentColor: UIColor, contentsColor: UIColor, isOverColoredContents: Bool, transition: ContainedViewLayoutTransition) {
        self.backgroundContentColor = backgroundContentColor
        self.isOverColoredContents = isOverColoredContents
        self.contentsColor = contentsColor
        if PatchgramDesign.isLegacyDesignEnabled {
            self.updateLegacyContentsColor(backgroundContentColor: backgroundContentColor, contentsColor: contentsColor, canBeExpanded: !isOverColoredContents, transition: transition)
            return
        }

        guard let presentationData = self.presentationData else {
            return
        }
        
        // Old Design: the collapsed/edit states use the colour the header resolved (12.0 accent),
        // not the glass-era grey.
        let normalButtonContentsColor: UIColor = (self.isOverColoredContents || PatchgramDesign.isLegacyDesignEnabled) ? self.contentsColor : presentationData.theme.chat.inputPanel.panelControlColor
        let expandedButtonContentsColor: UIColor = self.contentsColor
        
        for (spec, button) in self.leftButtonNodes {
            button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: spec.isForExpandedView ? expandedButtonContentsColor : normalButtonContentsColor, showsBackTitle: !self.isOverColoredContents, transition: transition)
        }
        
        for spec in self.currentRightButtons {
            guard let button = self.rightButtonNodes[spec] else {
                continue
            }
            button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: spec.isForExpandedView ? expandedButtonContentsColor : normalButtonContentsColor, showsBackTitle: !self.isOverColoredContents, transition: transition)
        }
        for (spec, button) in self.rightButtonNodes {
            if !self.currentRightButtons.contains(where: { $0 == spec }) {
                button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: spec.isForExpandedView ? expandedButtonContentsColor : normalButtonContentsColor, showsBackTitle: !self.isOverColoredContents, transition: transition)
            }
        }
        

        self.updateBackgroundColors(transition: ComponentTransition(transition))
    }

    func update(size: CGSize, presentationData: PresentationData, leftButtons: [PeerInfoHeaderNavigationButtonSpec], rightButtons: [PeerInfoHeaderNavigationButtonSpec], expandFraction: CGFloat, shouldAnimateIn: Bool, transition: ContainedViewLayoutTransition) {
        if PatchgramDesign.isLegacyDesignEnabled {
            self.updateLegacy(size: size, presentationData: presentationData, leftButtons: leftButtons, rightButtons: rightButtons, expandFraction: expandFraction, shouldAnimateIn: shouldAnimateIn, transition: transition)
            return
        }
        let replacesRightControls = !self.currentRightButtons.isEmpty && self.currentRightButtons != rightButtons
        let transition: ContainedViewLayoutTransition = replacesRightControls ? .immediate : transition
        transition.updateFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: size))
        
        let buttonHeight: CGFloat = 44.0
        
        // 12.0 stands its left buttons 24pt in (reference line 78); the glass header pulls them to
        // 16 because they live inside a capsule that has its own padding.
        let sideInset: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 24.0 : 16.0
        
        var normalLeftButtonsWidth: CGFloat = 0.0
        var expandedLeftButtonsWidth: CGFloat = 0.0
        
        let maxBlur: CGFloat = 5.0
        
        // Old Design: the collapsed/edit states use the colour the header resolved (12.0 accent),
        // not the glass-era grey.
        let normalButtonContentsColor: UIColor = (self.isOverColoredContents || PatchgramDesign.isLegacyDesignEnabled) ? self.contentsColor : presentationData.theme.chat.inputPanel.panelControlColor
        let expandedButtonContentsColor: UIColor = self.contentsColor
        
        if self.currentLeftButtons != leftButtons || presentationData.strings !== self.presentationData?.strings {
            self.currentLeftButtons = leftButtons
            
            for spec in leftButtons.reversed() {
                let buttonNode: PeerInfoHeaderNavigationButton
                var wasAdded = false
                if let current = self.leftButtonNodes[spec] {
                    buttonNode = current
                } else {
                    wasAdded = true
                    buttonNode = PeerInfoHeaderNavigationButton()
                    self.leftButtonNodes[spec] = buttonNode
                    self.leftButtonsContainer.addSubview(buttonNode.view)
                    buttonNode.action = { [weak self] _, gesture in
                        guard let strongSelf = self, let buttonNode = strongSelf.leftButtonNodes[spec] else {
                            return
                        }
                        strongSelf.performAction?(spec.key, buttonNode.contextSourceNode, gesture)
                    }
                }
                let buttonSize = buttonNode.update(key: spec.key, presentationData: presentationData, height: buttonHeight, hasBackdrop: self.isOverColoredContents)
                let buttonFrame = CGRect(origin: CGPoint(x: spec.isForExpandedView ? expandedLeftButtonsWidth : normalLeftButtonsWidth, y: 0.0), size: buttonSize)
                
                if spec.isForExpandedView {
                    expandedLeftButtonsWidth += buttonSize.width
                } else {
                    normalLeftButtonsWidth += buttonSize.width
                }
                let alphaFactor: CGFloat
                if case .back = spec.key {
                    alphaFactor = 1.0
                } else {
                    alphaFactor = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                }
                
                if wasAdded {
                    buttonNode.frame = buttonFrame
                    buttonNode.alpha = 0.0
                    ComponentTransition.immediate.setBlur(layer: buttonNode.layer, radius: maxBlur)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(transition).setBlur(layer: buttonNode.layer, radius: 0.0)
                    // The backdrop colour has to travel with the contents colour. Left unsaid it defaults to
                    // clear, and this pass — which runs whenever the header rebuilds its buttons, as it does
                    // on the way back from editing — silently wiped the backdrop out.
                    buttonNode.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: spec.isForExpandedView ? expandedButtonContentsColor : normalButtonContentsColor, showsBackTitle: !self.isOverColoredContents, transition: .immediate)
                } else {
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(transition).setBlur(layer: buttonNode.layer, radius: (1.0 - alphaFactor * alphaFactor) * maxBlur)
                }
            }
            var removeKeys: [PeerInfoHeaderNavigationButtonSpec] = []
            for (spec, _) in self.leftButtonNodes {
                if !leftButtons.contains(where: { $0 == spec }) {
                    removeKeys.append(spec)
                }
            }
            for spec in removeKeys {
                if let buttonNode = self.leftButtonNodes.removeValue(forKey: spec) {
                    buttonNode.view.removeFromSuperview()
                }
            }
        } else {
            for spec in leftButtons.reversed() {
                if let buttonNode = self.leftButtonNodes[spec] {
                    // Old Design only: the back button drops its word — and with it most of its width — the
                    // moment it gains a backdrop, and that happens while scrolling, when the button set has
                    // not changed and this branch is the only one running. Re-measuring here keeps the frame
                    // and the label in step; the glass path has no such flip and is left on the cached size.
                    let buttonSize = PatchgramDesign.isLegacyDesignEnabled ? buttonNode.update(key: spec.key, presentationData: presentationData, height: buttonHeight, hasBackdrop: self.isOverColoredContents) : buttonNode.bounds.size
                    let buttonFrame = CGRect(origin: CGPoint(x: spec.isForExpandedView ? expandedLeftButtonsWidth : normalLeftButtonsWidth, y: 0.0), size: buttonSize)
                    if spec.isForExpandedView {
                        expandedLeftButtonsWidth += buttonSize.width
                    } else {
                        normalLeftButtonsWidth += buttonSize.width
                    }
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    let alphaFactor: CGFloat
                    if case .back = spec.key {
                        alphaFactor = 1.0
                    } else {
                        alphaFactor = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                    }
                    
                    var buttonTransition = transition
                    if case let .animated(duration, curve) = buttonTransition, alphaFactor == 0.0 {
                        buttonTransition = .animated(duration: duration * 0.25, curve: curve)
                    }
                    buttonTransition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(buttonTransition).setBlur(layer: buttonNode.layer, radius: (1.0 - alphaFactor * alphaFactor) * maxBlur)
                }
            }
        }
        
        var normalRightButtonsWidth: CGFloat = 0.0
        var expandedRightButtonsWidth: CGFloat = 0.0
        
        if self.currentRightButtons != rightButtons || presentationData.strings !== self.presentationData?.strings {
            self.currentRightButtons = rightButtons
            
            for spec in rightButtons {
                let buttonNode: PeerInfoHeaderNavigationButton
                var wasAdded = false
                
                var key = spec.key
                if key == .more || key == .search || key == .sort {
                    key = .moreSearchSort
                }
                
                if let current = self.rightButtonNodes[spec] {
                    buttonNode = current
                } else {
                    wasAdded = true
                    buttonNode = PeerInfoHeaderNavigationButton()
                    self.rightButtonNodes[spec] = buttonNode
                    self.rightButtonsContainer.addSubview(buttonNode.view)
                }
                buttonNode.action = { [weak self] _, gesture in
                    guard let strongSelf = self, let buttonNode = strongSelf.rightButtonNodes[spec] else {
                        return
                    }
                    strongSelf.performAction?(spec.key, buttonNode.contextSourceNode, gesture)
                }
                let buttonSize = buttonNode.update(key: spec.key, presentationData: presentationData, height: buttonHeight, hasBackdrop: self.isOverColoredContents)
                let buttonFrame = CGRect(origin: CGPoint(x: spec.isForExpandedView ? expandedRightButtonsWidth : normalRightButtonsWidth, y: 0.0), size: buttonSize)
                if spec.isForExpandedView {
                    expandedRightButtonsWidth += buttonSize.width
                } else {
                    normalRightButtonsWidth += buttonSize.width
                }
                let alphaFactor: CGFloat = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                if wasAdded {
                    // The backdrop colour has to travel with the contents colour. Left unsaid it defaults to
                    // clear, and this pass — which runs whenever the header rebuilds its buttons, as it does
                    // on the way back from editing — silently wiped the backdrop out.
                    buttonNode.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: spec.isForExpandedView ? expandedButtonContentsColor : normalButtonContentsColor, showsBackTitle: !self.isOverColoredContents, transition: .immediate)
                    
                    if shouldAnimateIn {
                        if key == .moreSearchSort || key == .searchWithTags || key == .standaloneSearch || key == .giftManager {
                            buttonNode.layer.animateScale(from: 0.001, to: 1.0, duration: 0.2)
                        }
                    }
                    
                    buttonNode.frame = buttonFrame
                    buttonNode.alpha = 0.0
                    ComponentTransition.immediate.setBlur(layer: buttonNode.layer, radius: maxBlur)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(transition).setBlur(layer: buttonNode.layer, radius: (1.0 - alphaFactor * alphaFactor) * maxBlur)
                } else {
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(transition).setBlur(layer: buttonNode.layer, radius: (1.0 - alphaFactor * alphaFactor) * maxBlur)
                }
            }
            var removeKeys: [PeerInfoHeaderNavigationButtonSpec] = []
            for (spec, _) in self.rightButtonNodes {
                if spec.key == .moreSearchSort {
                    if !rightButtons.contains(where: { $0.key == .more || $0.key == .search || $0.key == .sort }) {
                        removeKeys.append(spec)
                    }
                } else if !rightButtons.contains(where: { $0 == spec }) {
                    removeKeys.append(spec)
                }
            }
            for spec in removeKeys {
                if let buttonNode = self.rightButtonNodes.removeValue(forKey: spec) {
                    if spec.key == .moreSearchSort || spec.key == .searchWithTags || spec.key == .standaloneSearch || spec.key == .giftManager {
                        buttonNode.layer.animateAlpha(from: buttonNode.alpha, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak buttonNode] _ in
                            buttonNode?.view.removeFromSuperview()
                        })
                        buttonNode.layer.animateScale(from: 1.0, to: 0.001, duration: 0.2, removeOnCompletion: false)
                    } else {
                        buttonNode.view.removeFromSuperview()
                    }
                }
            }
        } else {
            for spec in rightButtons {
                var key = spec.key
                if key == .more || key == .search || key == .sort {
                    key = .moreSearchSort
                }
                
                if let buttonNode = self.rightButtonNodes[spec] {
                    let buttonSize = buttonNode.bounds.size
                    let buttonFrame = CGRect(origin: CGPoint(x: spec.isForExpandedView ? expandedRightButtonsWidth : normalRightButtonsWidth, y: 0.0), size: buttonSize)
                    if spec.isForExpandedView {
                        expandedRightButtonsWidth += buttonSize.width
                    } else {
                        normalRightButtonsWidth += buttonSize.width
                    }
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    let alphaFactor: CGFloat = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                    
                    var buttonTransition = transition
                    if case let .animated(duration, curve) = buttonTransition, alphaFactor == 0.0 {
                        buttonTransition = .animated(duration: duration * 0.25, curve: curve)
                    }
                    buttonTransition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    ComponentTransition(transition).setBlur(layer: buttonNode.layer, radius: (1.0 - alphaFactor * alphaFactor) * maxBlur)
                }
            }
        }
        self.presentationData = presentationData
        
        // 12.0 puts the back button at the top of the row and lets the button centre its own contents
        // in it; the extra 2 is the glass capsule's nudge.
        let buttonsY: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 0.0 : (floor((size.height - buttonHeight) * 0.5) + 2.0)
        
        let leftButtonsWidth = (1.0 - expandFraction) * normalLeftButtonsWidth + expandFraction * expandedLeftButtonsWidth
        let rightButtonsWidth = (1.0 - expandFraction) * normalRightButtonsWidth + expandFraction * expandedRightButtonsWidth
        
        // Under 44pt wide the glass header slides the capsule in from off-screen. Old Design has no
        // capsule, and its back button is deliberately narrow — the word beside it overhangs — so
        // the same rule would shove the button off the edge.
        let slidesNarrowButtonsIn = !PatchgramDesign.isLegacyDesignEnabled
        var leftButtonsFrame = CGRect(origin: CGPoint(x: sideInset, y: buttonsY), size: CGSize(width: max(44.0, leftButtonsWidth), height: buttonHeight))
        if slidesNarrowButtonsIn, leftButtonsWidth < 44.0 {
            let leftFraction = leftButtonsWidth / 44.0
            leftButtonsFrame.origin.x = floorToScreenPixels(leftFraction * sideInset + (1.0 - leftFraction) * (-44.0))
        }
        var rightButtonsFrame = CGRect(origin: CGPoint(x: size.width - sideInset - rightButtonsWidth, y: buttonsY), size: CGSize(width: max(44.0, rightButtonsWidth), height: buttonHeight))
        if slidesNarrowButtonsIn, rightButtonsWidth < 44.0 {
            let rightFraction = rightButtonsWidth / 44.0
            rightButtonsFrame.origin.x = floorToScreenPixels(rightFraction * (size.width - sideInset - 44.0) + (1.0 - rightFraction) * size.width)
        }

        // Old Design writes the editing words bare on the bar: "Cancel" starts at the 24pt inset
        // itself, and the right-hand word ends a further 8pt in from that inset. The button carries
        // 12pt of padding on each side of its word (its capsule is its own frame), so the group is
        // nudged to land the word — and with it the capsule, which overhangs the word by exactly
        // that padding — on those positions. Keyed to the editing pair alone: the other groups
        // (back, the icon rows) were laid out against the unshifted inset and must not move.
        if PatchgramDesign.isLegacyDesignEnabled {
            if leftButtons.count == 1, leftButtons[0].key == .cancel {
                leftButtonsFrame.origin.x -= 12.0
            }
            if rightButtons.count == 1, rightButtons[0].key == .done, !rightButtons[0].isForExpandedView {
                rightButtonsFrame.origin.x += 4.0
            }
            // The settings header pair. The QR glyph is centred in its 44pt cell, so the cell steps
            // out by its 7pt of padding to land the glyph on the inset; Edit's word carries 12pt of
            // its own, and the word ends a further 8pt in. On a plain bar both then take one more
            // step outward (8 left, 16 right) — but that step depends on isOverColoredContents,
            // whose flip reaches updateContentsColor with an animated transition while this layout
            // pass runs with .immediate during scrolling. So only the state-independent part lives
            // in the frame; the extra step is a sublayer-transform offset (12.0's own mechanism,
            // its canBeExpanded ? -8/16 : 0), applied where the animated transition arrives. Keyed
            // to the exact lone-button groups so the icon rows of other profiles do not move.
            if leftButtons.count == 1, leftButtons[0].key == .qrCode, !leftButtons[0].isForExpandedView {
                leftButtonsFrame.origin.x -= 7.0
            }
            if rightButtons.count == 1, rightButtons[0].key == .edit, !rightButtons[0].isForExpandedView {
                rightButtonsFrame.origin.x += 4.0
            }
        }

        transition.updateFrame(view: self.leftButtonsBackground, frame: leftButtonsFrame)
        transition.updateFrame(view: self.leftButtonsContainer, frame: CGRect(origin: CGPoint(), size: leftButtonsFrame.size))
        self.leftButtonsContainer.layer.cornerRadius = leftButtonsFrame.height * 0.5
        
        transition.updateFrame(view: self.rightButtonsBackground, frame: rightButtonsFrame)
        transition.updateFrame(view: self.rightButtonsContainer, frame: CGRect(origin: CGPoint(), size: rightButtonsFrame.size))
        self.rightButtonsContainer.layer.cornerRadius = rightButtonsFrame.height * 0.5


        
        // Normal and expanded buttons crossfade with expandFraction; the back button
        // exists in both sets but is drawn as one.
        func visibleButtonCount(_ buttons: [PeerInfoHeaderNavigationButtonSpec]) -> Int {
            return Set(buttons.filter({ $0.key == .back || ($0.isForExpandedView ? expandFraction > 0.0 : expandFraction < 1.0) }).map(\.key)).count
        }
        self.leftButtonsBackground.morphsIntoContextMenu = visibleButtonCount(leftButtons) == 1
        self.rightButtonsBackground.morphsIntoContextMenu = visibleButtonCount(rightButtons) == 1

        if replacesRightControls {
            // Replacing only the inner material does not discard UIGlassContainerEffect's old
            // merged shape. Start a fresh group and container after laying out the new controls.
            let previousContainer = self.backgroundContainer
            let previousRight = self.rightButtonsBackground
            previousRight.reclaimGlass()
            let right = GlassContextExtractableContainer()
            right.frame = previousRight.frame
            right.morphsIntoContextMenu = previousRight.morphsIntoContextMenu
            right.contentView.addSubview(self.rightButtonsContainer)
            self.rightButtonsBackground = right
            let container = GlassBackgroundContainerView()
            container.frame = previousContainer.frame
            container.contentView.addSubview(self.leftButtonsBackground)
            container.contentView.addSubview(right)
            self.view.insertSubview(container, belowSubview: previousContainer)
            previousRight.removeFromSuperview()
            previousContainer.removeFromSuperview()
            self.backgroundContainer = container
        }
        self.updateBackgroundColors(transition: ComponentTransition(transition))
    }
    
    private func updateBackgroundColors(transition: ComponentTransition) {
        guard let presentationData = self.presentationData else {
            return
        }
        
        let leftButtonsSize = self.leftButtonsBackground.bounds.size
        let rightButtonsSize = self.rightButtonsBackground.bounds.size
        
        let tintColor: GlassBackgroundView.TintColor
        let tintIsDark: Bool
        if PatchgramDesign.isLegacyDesignEnabled {
            // 12.0 had no shared capsule behind the header buttons at all — collapsed and edit
            // states drew bare tinted text/icons. .clear leaves the containers as invisible
            // passthrough hosts.
            tintIsDark = presentationData.theme.overallDarkAppearance
            tintColor = .init(kind: .clear)
        } else if self.isOverColoredContents {
            // Expanded profile controls already provide their resolved foreground colour. Use it
            // to select the glass material instead of the device theme.
            tintIsDark = self.contentsColor.lightness > 0.5
            tintColor = patchgramProfileNavigationGlassTint(isDark: tintIsDark, nativeColor: self.backgroundContentColor)
        } else {
            // The customized profile theme can have the opposite contrast from the system theme.
            // This also covers the collapsed header state where the controls are no longer marked
            // as being over coloured content.
            tintIsDark = presentationData.theme.chat.inputPanel.panelControlColor.lightness > 0.5
            tintColor = patchgramProfileNavigationPanelTint(isDark: tintIsDark)
        }
        
        self.backgroundContainer.update(size: self.backgroundContainer.bounds.size, isDark: tintIsDark, transition: transition)
        
        self.rightButtonsBackground.update(size: rightButtonsSize, cornerRadius: rightButtonsSize.height * 0.5, isDark: tintIsDark, tintColor: tintColor, isInteractive: true, transition: transition)
        self.leftButtonsBackground.update(size: leftButtonsSize, cornerRadius: leftButtonsSize.height * 0.5, isDark: tintIsDark, tintColor: tintColor, isInteractive: true, transition: transition)
    }

    // Telegram 12.0 places and animates each button independently of the glass groups.
    private func updateLegacyContentsColor(backgroundContentColor: UIColor, contentsColor: UIColor, canBeExpanded: Bool, transition: ContainedViewLayoutTransition) {
        self.backgroundContentColor = backgroundContentColor
        self.contentsColor = contentsColor
        self.legacyCanBeExpanded = canBeExpanded

        for (_, button) in self.legacyLeftButtonNodes {
            button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: self.contentsColor, showsBackTitle: canBeExpanded, transition: transition)
            transition.updateSublayerTransformOffset(layer: button.layer, offset: CGPoint(x: self.legacyCanBeExpanded ? -8.0 : 0.0, y: 0.0))
        }

        var accumulatedRightButtonOffset: CGFloat = canBeExpanded ? 16.0 : 0.0
        for spec in self.currentRightButtons.reversed() {
            let key: PeerInfoHeaderNavigationButtonKey = (spec.key == .more || spec.key == .search || spec.key == .sort) ? .moreSearchSort : spec.key
            guard let button = self.legacyRightButtonNodes[key] else {
                continue
            }
            button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: self.contentsColor, showsBackTitle: canBeExpanded, transition: transition)
            if !spec.isForExpandedView {
                transition.updateSublayerTransformOffset(layer: button.layer, offset: CGPoint(x: accumulatedRightButtonOffset, y: 0.0))
                if self.backgroundContentColor.alpha != 0.0 {
                    accumulatedRightButtonOffset -= 6.0
                }
            }
        }
        for (key, button) in self.legacyRightButtonNodes {
            if !self.currentRightButtons.contains(where: {
                let currentKey: PeerInfoHeaderNavigationButtonKey = ($0.key == .more || $0.key == .search || $0.key == .sort) ? .moreSearchSort : $0.key
                return currentKey == key
            }) {
                button.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: self.contentsColor, showsBackTitle: canBeExpanded, transition: transition)
                transition.updateSublayerTransformOffset(layer: button.layer, offset: CGPoint(x: 0.0, y: 0.0))
            }
        }
    }

    private func updateLegacy(size: CGSize, presentationData: PresentationData, leftButtons: [PeerInfoHeaderNavigationButtonSpec], rightButtons: [PeerInfoHeaderNavigationButtonSpec], expandFraction: CGFloat, shouldAnimateIn: Bool, transition: ContainedViewLayoutTransition) {
        let sideInset: CGFloat = 24.0
        let expandedSideInset: CGFloat = 16.0

        let maximumExpandOffset: CGFloat = 14.0
        let expandOffset: CGFloat = -expandFraction * maximumExpandOffset

        if self.currentLeftButtons != leftButtons || presentationData.strings !== self.presentationData?.strings {
            self.currentLeftButtons = leftButtons

            var nextRegularButtonOrigin = sideInset
            var nextExpandedButtonOrigin = sideInset
            for spec in leftButtons.reversed() {
                let buttonNode: PeerInfoHeaderNavigationButton
                var wasAdded = false
                if let current = self.legacyLeftButtonNodes[spec.key] {
                    buttonNode = current
                } else {
                    wasAdded = true
                    buttonNode = PeerInfoHeaderNavigationButton()
                    self.legacyLeftButtonNodes[spec.key] = buttonNode
                    self.addSubnode(buttonNode)
                    buttonNode.action = { [weak self] _, gesture in
                        guard let strongSelf = self, let buttonNode = strongSelf.legacyLeftButtonNodes[spec.key] else {
                            return
                        }
                        strongSelf.performAction?(spec.key, buttonNode.contextSourceNode, gesture)
                    }
                }
                let buttonSize = buttonNode.update(key: spec.key, presentationData: presentationData, height: size.height, hasBackdrop: self.isOverColoredContents)
                var nextButtonOrigin = spec.isForExpandedView ? nextExpandedButtonOrigin : nextRegularButtonOrigin

                let buttonY: CGFloat
                if case .back = spec.key {
                    buttonY = 0.0
                } else {
                    buttonY = expandOffset + (spec.isForExpandedView ? maximumExpandOffset : 0.0)
                }
                let buttonFrame = CGRect(origin: CGPoint(x: nextButtonOrigin, y: buttonY), size: buttonSize)

                nextButtonOrigin += buttonSize.width + 4.0
                if spec.isForExpandedView {
                    nextExpandedButtonOrigin = nextButtonOrigin
                } else {
                    nextRegularButtonOrigin = nextButtonOrigin
                }
                let alphaFactor: CGFloat
                if case .back = spec.key {
                    alphaFactor = 1.0
                } else {
                    alphaFactor = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                }
                if wasAdded {
                    buttonNode.frame = buttonFrame
                    buttonNode.alpha = 0.0
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                    buttonNode.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: self.contentsColor, showsBackTitle: self.legacyCanBeExpanded, transition: .immediate)

                    transition.updateSublayerTransformOffset(layer: buttonNode.layer, offset: CGPoint(x: self.legacyCanBeExpanded ? -8.0 : 0.0, y: 0.0))
                } else {
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                }
            }
            var removeKeys: [PeerInfoHeaderNavigationButtonKey] = []
            for (key, _) in self.legacyLeftButtonNodes {
                if !leftButtons.contains(where: { $0.key == key }) {
                    removeKeys.append(key)
                }
            }
            for key in removeKeys {
                if let buttonNode = self.legacyLeftButtonNodes.removeValue(forKey: key) {
                    buttonNode.removeFromSupernode()
                }
            }
        } else {
            var nextRegularButtonOrigin = sideInset
            var nextExpandedButtonOrigin = sideInset
            for spec in leftButtons.reversed() {
                if let buttonNode = self.legacyLeftButtonNodes[spec.key] {
                    let buttonSize = buttonNode.bounds.size
                    var nextButtonOrigin = spec.isForExpandedView ? nextExpandedButtonOrigin : nextRegularButtonOrigin
                    let buttonY: CGFloat
                    if case .back = spec.key {
                        buttonY = 0.0
                    } else {
                        buttonY = expandOffset + (spec.isForExpandedView ? maximumExpandOffset : 0.0)
                    }
                    let buttonFrame = CGRect(origin: CGPoint(x: nextButtonOrigin, y: buttonY), size: buttonSize)
                    nextButtonOrigin += buttonSize.width + 4.0
                    if spec.isForExpandedView {
                        nextExpandedButtonOrigin = nextButtonOrigin
                    } else {
                        nextRegularButtonOrigin = nextButtonOrigin
                    }
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    let alphaFactor: CGFloat
                    if case .back = spec.key {
                        alphaFactor = 1.0
                    } else {
                        alphaFactor = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                    }

                    var buttonTransition = transition
                    if case let .animated(duration, curve) = buttonTransition, alphaFactor == 0.0 {
                        buttonTransition = .animated(duration: duration * 0.25, curve: curve)
                    }
                    buttonTransition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                }
            }
        }

        var accumulatedRightButtonOffset: CGFloat = self.legacyCanBeExpanded ? 16.0 : 0.0
        if self.currentRightButtons != rightButtons || presentationData.strings !== self.presentationData?.strings {
            self.currentRightButtons = rightButtons

            var nextRegularButtonOrigin = size.width - sideInset - 8.0
            var nextExpandedButtonOrigin = size.width - expandedSideInset
            for spec in rightButtons.reversed() {
                let buttonNode: PeerInfoHeaderNavigationButton
                var wasAdded = false

                var key = spec.key
                if key == .more || key == .search || key == .sort {
                    key = .moreSearchSort
                }

                if let current = self.legacyRightButtonNodes[key] {
                    buttonNode = current
                } else {
                    wasAdded = true
                    buttonNode = PeerInfoHeaderNavigationButton()
                    self.legacyRightButtonNodes[key] = buttonNode
                    self.addSubnode(buttonNode)
                }
                buttonNode.action = { [weak self] _, gesture in
                    guard let strongSelf = self, let buttonNode = strongSelf.legacyRightButtonNodes[key] else {
                        return
                    }
                    strongSelf.performAction?(spec.key, buttonNode.contextSourceNode, gesture)
                }
                let buttonSize = buttonNode.update(key: spec.key, presentationData: presentationData, height: size.height, hasBackdrop: self.isOverColoredContents)
                var nextButtonOrigin = spec.isForExpandedView ? nextExpandedButtonOrigin : nextRegularButtonOrigin
                let buttonFrame = CGRect(origin: CGPoint(x: nextButtonOrigin - buttonSize.width, y: expandOffset + (spec.isForExpandedView ? maximumExpandOffset : 0.0)), size: buttonSize)
                nextButtonOrigin -= buttonSize.width + 15.0
                if spec.isForExpandedView {
                    nextExpandedButtonOrigin = nextButtonOrigin
                } else {
                    nextRegularButtonOrigin = nextButtonOrigin
                }
                let alphaFactor: CGFloat = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)
                if wasAdded {
                    buttonNode.updateContentsColor(backgroundColor: self.backgroundContentColor, contentsColor: self.contentsColor, showsBackTitle: self.legacyCanBeExpanded, transition: .immediate)

                    if shouldAnimateIn {
                        if key == .moreSearchSort || key == .searchWithTags || key == .standaloneSearch || key == .giftManager {
                            buttonNode.layer.animateScale(from: 0.001, to: 1.0, duration: 0.2)
                        }
                    }

                    buttonNode.frame = buttonFrame
                    buttonNode.alpha = 0.0
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)

                    if !spec.isForExpandedView {
                        transition.updateSublayerTransformOffset(layer: buttonNode.layer, offset: CGPoint(x: accumulatedRightButtonOffset, y: 0.0))
                        if self.backgroundContentColor.alpha != 0.0 {
                            accumulatedRightButtonOffset -= 6.0
                        }
                    } else {
                        transition.updateSublayerTransformOffset(layer: buttonNode.layer, offset: .zero)
                    }
                } else {
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    transition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                }
            }
            var removeKeys: [PeerInfoHeaderNavigationButtonKey] = []
            for (key, _) in self.legacyRightButtonNodes {
                if key == .moreSearchSort {
                    if !rightButtons.contains(where: { $0.key == .more || $0.key == .search || $0.key == .sort }) {
                        removeKeys.append(key)
                    }
                } else if !rightButtons.contains(where: { $0.key == key }) {
                    removeKeys.append(key)
                }
            }
            for key in removeKeys {
                if let buttonNode = self.legacyRightButtonNodes.removeValue(forKey: key) {
                    if key == .moreSearchSort || key == .searchWithTags || key == .standaloneSearch || key == .giftManager {
                        buttonNode.layer.animateAlpha(from: buttonNode.alpha, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak buttonNode] _ in
                            buttonNode?.removeFromSupernode()
                        })
                        buttonNode.layer.animateScale(from: 1.0, to: 0.001, duration: 0.2, removeOnCompletion: false)
                    } else {
                        buttonNode.removeFromSupernode()
                    }
                }
            }
        } else {
            var nextRegularButtonOrigin = size.width - sideInset - 8.0
            var nextExpandedButtonOrigin = size.width - expandedSideInset

            for spec in rightButtons.reversed() {
                var key = spec.key
                if key == .more || key == .search || key == .sort {
                    key = .moreSearchSort
                }

                if let buttonNode = self.legacyRightButtonNodes[key] {
                    let buttonSize = buttonNode.bounds.size
                    var nextButtonOrigin = spec.isForExpandedView ? nextExpandedButtonOrigin : nextRegularButtonOrigin
                    let buttonFrame = CGRect(origin: CGPoint(x: nextButtonOrigin - buttonSize.width, y: expandOffset + (spec.isForExpandedView ? maximumExpandOffset : 0.0)), size: buttonSize)
                    nextButtonOrigin -= buttonSize.width + 15.0
                    if spec.isForExpandedView {
                        nextExpandedButtonOrigin = nextButtonOrigin
                    } else {
                        nextRegularButtonOrigin = nextButtonOrigin
                    }
                    transition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
                    let alphaFactor: CGFloat = spec.isForExpandedView ? expandFraction : (1.0 - expandFraction)

                    var buttonTransition = transition
                    if case let .animated(duration, curve) = buttonTransition, alphaFactor == 0.0 {
                        buttonTransition = .animated(duration: duration * 0.25, curve: curve)
                    }
                    buttonTransition.updateAlpha(node: buttonNode, alpha: alphaFactor * alphaFactor)
                }
            }
        }
        self.presentationData = presentationData
        self.leftButtonNodes = Dictionary(uniqueKeysWithValues: leftButtons.compactMap { spec in
            self.legacyLeftButtonNodes[spec.key].map { (spec, $0) }
        })
        self.rightButtonNodes = Dictionary(uniqueKeysWithValues: rightButtons.compactMap { spec in
            let key: PeerInfoHeaderNavigationButtonKey = (spec.key == .more || spec.key == .search || spec.key == .sort) ? .moreSearchSort : spec.key
            return self.legacyRightButtonNodes[key].map { (spec, $0) }
        })
    }
}
