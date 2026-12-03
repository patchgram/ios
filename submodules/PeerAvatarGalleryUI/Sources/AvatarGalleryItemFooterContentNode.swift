import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import GalleryUI
import ComponentFlow
import GlassControls
import TelegramStringFormatting
import PatchgramDesignCore

private let legacyDeleteImage = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/MessageSelectionTrash"), color: .white)
private let legacyActionImage = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/MessageSelectionForward"), color: .white)

private let nameFont = Font.medium(15.0)
private let dateFont = Font.regular(14.0)

enum AvatarGalleryItemFooterContent {
    case info
    case own(Bool)
}

final class AvatarGalleryItemFooterContentNode: GalleryFooterContentNode {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var strings: PresentationStrings
    
    private let buttonPanel = ComponentView<Empty>()
    /// 12.0's two flat bar buttons. Built only for Old Design, which draws them instead of the
    /// glass control panel.
    private let legacyDeleteButton: UIButton?
    private let legacyActionButton: UIButton?
    private let isLegacyDesign: Bool = PatchgramDesign.isLegacyDesignEnabled
    /// 12.0's caption block. The glass footer has none — the peer's name and the photo's date live
    /// in the navigation bar title there — so these are built only for Old Design and stay nil
    /// otherwise rather than sitting invisible under the glass control panel.
    private let nameNode: ASTextNode?
    private let dateNode: ASTextNode?
    private let mainNode: ASTextNode
    private let setMainButton: HighlightableButtonNode
    
    private var currentTypeText: String?
    private var displayActionButton: Bool = true
    
    private var validLayout: (CGSize, LayoutMetrics, CGFloat, CGFloat, CGFloat, CGFloat)?
    
    var delete: ((UIView) -> Void)? {
        didSet {
            self.legacyDeleteButton?.isHidden = self.delete == nil
            self.requestLayout?(.immediate)
        }
    }
    
    var share: ((GalleryControllerInteraction) -> Void)?
    
    var setMain: (() -> Void)?
    
    init(context: AccountContext, presentationData: PresentationData) {
        self.context = context
        self.presentationData = presentationData
        self.strings = presentationData.strings
        
        if PatchgramDesign.isLegacyDesignEnabled {
            let legacyDeleteButton = UIButton()
            legacyDeleteButton.isHidden = true
            legacyDeleteButton.setImage(legacyDeleteImage, for: [.normal])
            self.legacyDeleteButton = legacyDeleteButton
            
            let legacyActionButton = UIButton()
            legacyActionButton.setImage(legacyActionImage, for: [.normal])
            self.legacyActionButton = legacyActionButton
            
            let nameNode = ASTextNode()
            nameNode.maximumNumberOfLines = 1
            nameNode.isUserInteractionEnabled = false
            nameNode.displaysAsynchronously = false
            self.nameNode = nameNode

            let dateNode = ASTextNode()
            dateNode.maximumNumberOfLines = 1
            dateNode.isUserInteractionEnabled = false
            dateNode.displaysAsynchronously = false
            self.dateNode = dateNode
        } else {
            self.legacyDeleteButton = nil
            self.legacyActionButton = nil
            self.nameNode = nil
            self.dateNode = nil
        }

        self.setMainButton = HighlightableButtonNode()
        self.setMainButton.isHidden = true
        self.setMainButton.isAccessibilityElement = true
        self.setMainButton.accessibilityTraits = .button
        
        self.mainNode = ASTextNode()
        self.mainNode.maximumNumberOfLines = 1
        self.mainNode.isUserInteractionEnabled = false
        self.mainNode.displaysAsynchronously = false
        
        super.init()
        
        if let legacyDeleteButton = self.legacyDeleteButton, let legacyActionButton = self.legacyActionButton {
            self.view.addSubview(legacyActionButton)
            self.view.addSubview(legacyDeleteButton)
            legacyDeleteButton.addTarget(self, action: #selector(self.deleteButtonPressed), for: [.touchUpInside])
            legacyActionButton.addTarget(self, action: #selector(self.actionButtonPressed), for: [.touchUpInside])
        }
        if let nameNode = self.nameNode, let dateNode = self.dateNode {
            self.addSubnode(nameNode)
            self.addSubnode(dateNode)
        }
        self.addSubnode(self.setMainButton)
        self.addSubnode(self.mainNode)
        
        self.setMainButton.addTarget(self, action: #selector(self.setMainButtonPressed), forControlEvents: .touchUpInside)
    }
        
    func setEntry(_ entry: AvatarGalleryEntry, content: AvatarGalleryItemFooterContent) {
        var typeText: String?
        var buttonText: String?
        var canShare = true

        if let nameNode = self.nameNode, let dateNode = self.dateNode {
            let caption = entry.patchgramCaption(strings: self.presentationData.strings, nameDisplayOrder: self.presentationData.nameDisplayOrder, dateTimeFormat: self.presentationData.dateTimeFormat)
            nameNode.attributedText = caption.map { NSAttributedString(string: $0.name, font: nameFont, textColor: .white) }
            dateNode.attributedText = caption?.date.map { NSAttributedString(string: $0, font: dateFont, textColor: .white) }
        }
        switch entry {
            case let .image(_, _, _, videoRepresentations, peer, _, _, _, _, _, _, _):
                if (!videoRepresentations.isEmpty) {
                    typeText = self.strings.ProfilePhoto_MainVideo
                    buttonText = self.strings.ProfilePhoto_SetMainVideo
                } else {
                    typeText = self.strings.ProfilePhoto_MainPhoto
                    buttonText = self.strings.ProfilePhoto_SetMainPhoto
                }
            
                if let peer = peer {
                    canShare = !peer.isCopyProtectionEnabled
                }
            default:
                break
        }
        
        if self.currentTypeText != typeText {
            self.currentTypeText = typeText
            
            self.mainNode.attributedText = NSAttributedString(string: typeText ?? "", font: Font.regular(17.0), textColor: UIColor(rgb: 0x808080))
            self.setMainButton.setAttributedTitle(NSAttributedString(string: buttonText ?? "", font: Font.regular(17.0), textColor: .white), for: .normal)
            self.setMainButton.accessibilityLabel = buttonText
            
            if let validLayout = self.validLayout {
                let _ = self.updateLayout(size: validLayout.0, metrics: validLayout.1, leftInset: validLayout.2, rightInset: validLayout.3, bottomInset: validLayout.4, contentInset: validLayout.5, transition: .immediate)
            }
        }
        
        if self.displayActionButton != canShare {
            self.displayActionButton = canShare
            self.legacyActionButton?.isHidden = !canShare
            self.requestLayout?(.immediate)
        }
        
        switch content {
            case .info:
                self.nameNode?.isHidden = false
                self.dateNode?.isHidden = false
                self.mainNode.isHidden = true
                self.setMainButton.isHidden = true
            case let .own(isMainPhoto):
                // Your own photos put "set as main" where the caption goes, exactly as 12.0 does.
                self.nameNode?.isHidden = true
                self.dateNode?.isHidden = true
                self.mainNode.isHidden = !isMainPhoto
                self.setMainButton.isHidden = isMainPhoto
        }
    }
    
    override func updateLayout(size: CGSize, metrics: LayoutMetrics, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, contentInset: CGFloat, transition: ContainedViewLayoutTransition) -> LayoutInfo {
        self.validLayout = (size, metrics, leftInset, rightInset, bottomInset, contentInset)
        
        let width = size.width
        // 12.0's bar is 44pt tall and puts its buttons at the very edges; the glass panel needs the
        // extra 10pt and an inset of its own.
        var panelHeight: CGFloat = (self.isLegacyDesign ? 44.0 : 54.0) + bottomInset
        panelHeight += contentInset
        
        var buttonPanelInsets = UIEdgeInsets()
        buttonPanelInsets.left = 8.0
        buttonPanelInsets.right = 8.0
        buttonPanelInsets.bottom = bottomInset + 8.0
        if bottomInset <= 32.0 {
            buttonPanelInsets.left += 18.0
            buttonPanelInsets.right += 18.0
        }
        // Beside a side strip (iPhone Duo) the controls keep to the band between the side insets: in folded
        // landscape-left the strip's status block sits at the bottom, level with them. Equal side insets keep the
        // screen-wide panel.
        let stripInsets: (left: CGFloat, right: CGFloat) = leftInset != rightInset ? (leftInset, rightInset) : (0.0, 0.0)
        buttonPanelInsets.left += stripInsets.left
        buttonPanelInsets.right += stripInsets.right
        let controlsCenterX = stripInsets.left + (width - stripInsets.left - stripInsets.right) / 2.0
        
        let constrainedSize = CGSize(width: width - 44.0 * 2.0 - 8.0 * 2.0 - leftInset - rightInset, height: CGFloat.greatestFiniteMagnitude)
        let controlsY = self.isLegacyDesign ? (panelHeight - bottomInset - 44.0) : (panelHeight - buttonPanelInsets.bottom - 44.0)
        
        if let legacyActionButton = self.legacyActionButton, let legacyDeleteButton = self.legacyDeleteButton {
            legacyActionButton.frame = CGRect(origin: CGPoint(x: leftInset, y: controlsY), size: CGSize(width: 44.0, height: 44.0))
            legacyDeleteButton.frame = CGRect(origin: CGPoint(x: width - 44.0 - rightInset, y: controlsY), size: CGSize(width: 44.0, height: 44.0))
        }

        if let nameNode = self.nameNode, let dateNode = self.dateNode {
            let nameSize = nameNode.measure(constrainedSize)
            let dateSize = dateNode.measure(constrainedSize)
            if nameSize.height.isZero {
                nameNode.frame = CGRect(origin: CGPoint(x: floor((width - nameSize.width) / 2.0), y: controlsY), size: nameSize)
                dateNode.frame = CGRect(origin: CGPoint(x: floor((width - dateSize.width) / 2.0), y: controlsY + floor((44.0 - dateSize.height) / 2.0)), size: dateSize)
            } else {
                // 12.0 stacks the two with no gap and centres the pair in the 44pt control row.
                let stackY = controlsY + floor((44.0 - dateSize.height - nameSize.height) / 2.0)
                nameNode.frame = CGRect(origin: CGPoint(x: floor((width - nameSize.width) / 2.0), y: stackY), size: nameSize)
                dateNode.frame = CGRect(origin: CGPoint(x: floor((width - dateSize.width) / 2.0), y: stackY + nameSize.height), size: dateSize)
            }
        }

        let mainSize = self.mainNode.measure(constrainedSize)
        self.mainNode.frame = CGRect(origin: CGPoint(x: floor(controlsCenterX - mainSize.width / 2.0), y: controlsY + floor((44.0 - mainSize.height) / 2.0)), size: mainSize)

        let mainButtonSize = self.setMainButton.measure(constrainedSize)
        self.setMainButton.frame = CGRect(origin: CGPoint(x: floor(controlsCenterX - mainButtonSize.width / 2.0), y: controlsY + floor((44.0 - mainButtonSize.height) / 2.0)), size: mainButtonSize)

        var leftControlItems: [GlassControlGroupComponent.Item] = []
        var rightControlItems: [GlassControlGroupComponent.Item] = []
        
        if self.isLegacyDesign {
            return LayoutInfo(height: panelHeight, needsShadow: false)
        }

        if self.displayActionButton {
            leftControlItems.append(GlassControlGroupComponent.Item(
                id: AnyHashable("forward"),
                content: .icon("Chat/Input/Accessory Panels/MessageSelectionForward"),
                action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.actionButtonPressed()
                },
                accessibilityLabel: self.strings.Gallery_VoiceOver_Share
            ))
        }

        if self.delete != nil {
            rightControlItems.append(GlassControlGroupComponent.Item(
                id: AnyHashable("delete"),
                content: .icon("Chat/Input/Accessory Panels/MessageSelectionTrash"),
                action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.deleteButtonPressed()
                },
                accessibilityLabel: self.strings.Gallery_VoiceOver_Delete
            ))
        }

        if leftControlItems.isEmpty && rightControlItems.isEmpty {
            self.buttonPanel.view?.removeFromSuperview()
        } else {
            let buttonPanelSize = self.buttonPanel.update(
                transition: ComponentTransition(transition),
                component: AnyComponent(GlassControlPanelComponent(
                    theme: defaultDarkColorPresentationTheme,
                    leftItem: leftControlItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                        items: leftControlItems,
                        background: .panel
                    ),
                    centralItem: nil,
                    rightItem: rightControlItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                        items: rightControlItems,
                        background: .panel
                    ),
                    centerAlignmentIfPossible: true
                )),
                environment: {},
                containerSize: CGSize(width: size.width - buttonPanelInsets.left - buttonPanelInsets.right, height: 44.0)
            )
            let buttonPanelFrame = CGRect(origin: CGPoint(x: buttonPanelInsets.left, y: panelHeight - buttonPanelInsets.bottom - buttonPanelSize.height), size: buttonPanelSize)
            if let buttonPanelView = self.buttonPanel.view {
                if buttonPanelView.superview == nil {
                    self.view.addSubview(buttonPanelView)
                }
                ComponentTransition(transition).setFrame(view: buttonPanelView, frame: buttonPanelFrame)
            }
        }
        
        return LayoutInfo(height: panelHeight, needsShadow: false)
    }
    
    override func animateIn(fromHeight: CGFloat, previousContentNode: GalleryFooterContentNode, transition: ContainedViewLayoutTransition) {
        self.legacyDeleteButton?.alpha = 1.0
        self.legacyActionButton?.alpha = 1.0
        if let buttonPanelView = self.buttonPanel.view {
            buttonPanelView.alpha = 1.0
        }
        self.mainNode.alpha = 1.0
        self.nameNode?.alpha = 1.0
        self.dateNode?.alpha = 1.0
        self.setMainButton.alpha = 1.0
    }
    
    override func animateOut(toHeight: CGFloat, nextContentNode: GalleryFooterContentNode, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void) {
        self.legacyDeleteButton?.alpha = 0.0
        self.legacyActionButton?.alpha = 0.0
        if let buttonPanelView = self.buttonPanel.view {
            buttonPanelView.alpha = 0.0
        }
        self.mainNode.alpha = 0.0
        self.nameNode?.alpha = 0.0
        self.dateNode?.alpha = 0.0
        self.setMainButton.alpha = 0.0
        completion()
    }
    
    @objc private func deleteButtonPressed() {
        if let legacyDeleteButton = self.legacyDeleteButton {
            self.delete?(legacyDeleteButton)
            return
        }
        let sourceView: UIView
        if let buttonPanelView = self.buttonPanel.view as? GlassControlPanelComponent.View, let rightItemView = buttonPanelView.rightItemView, rightItemView.itemView(id: AnyHashable("delete")) != nil {
            sourceView = rightItemView.menuSourceView
        } else if let buttonPanelView = self.buttonPanel.view {
            sourceView = buttonPanelView
        } else {
            sourceView = self.view
        }
        self.delete?(sourceView)
    }
    
    @objc private func actionButtonPressed() {
        if let controllerInteraction = self.controllerInteraction {
            self.share?(controllerInteraction)
        }
    }
    
    @objc private func setMainButtonPressed() {
        self.setMain?()
    }
}
