import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import StickerResources
import ComponentFlow
import GlassBackgroundComponent
import PatchgramDesignCore

/// A still preview of the sticker attached to the current text composer.
public final class PatchgramAttachedStickerPreviewNode: ASDisplayNode {
    public var detach: (() -> Void)?
    private let imageNode = TransformImageNode()
    private let glassView = GlassBackgroundView()
    private let detachButton = UIButton(type: .system)
    private let fetchDisposable = MetaDisposable()
    private var file: TelegramMediaFile?

    public override init() {
        super.init()
        self.cornerRadius = 18.0
        self.view.addSubview(self.glassView)
        self.glassView.isUserInteractionEnabled = false
        self.addSubnode(self.imageNode)
        self.imageNode.isUserInteractionEnabled = false
        self.detachButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        self.detachButton.accessibilityLabel = patchgramLocalized("Detach sticker")
        self.detachButton.addTarget(self, action: #selector(self.detachPressed), for: .touchUpInside)
        self.view.addSubview(self.detachButton)
    }

    deinit {
        self.fetchDisposable.dispose()
    }

    @objc private func detachPressed() {
        self.detach?()
    }

    public func setSticker(_ reference: FileMediaReference, context: AccountContext, peerId: EnginePeer.Id?) {
        self.file = reference.media
        let userLocation: MediaResourceUserLocation = peerId.map { .peer($0) } ?? .other
        let file = reference.media
        if file.isAnimatedSticker || file.isVideoSticker {
            // This resource signal decodes a still image; no animation player is installed.
            self.imageNode.setSignal(chatMessageAnimatedSticker(postbox: context.account.postbox, userLocation: userLocation, file: file, small: false, size: CGSize(width: 192.0, height: 192.0), thumbnail: false))
        } else {
            self.imageNode.setSignal(chatMessageSticker(account: context.account, userLocation: userLocation, file: file, small: false))
        }
        self.fetchDisposable.set(freeMediaFileInteractiveFetched(account: context.account, userLocation: userLocation, fileReference: reference).startStrict())
    }

    public func update(size: CGSize, theme: PresentationTheme, transition: ContainedViewLayoutTransition) {
        let isLegacy = PatchgramDesign.isLegacyDesignEnabled
        self.backgroundColor = isLegacy ? theme.chat.inputPanel.panelBackgroundColor : .clear
        self.glassView.isHidden = isLegacy
        self.glassView.update(size: size, cornerRadius: 18.0, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))
        transition.updateFrame(view: self.glassView, frame: CGRect(origin: .zero, size: size))
        self.detachButton.tintColor = theme.chat.inputPanel.inputControlColor
        transition.updateFrame(view: self.detachButton, frame: CGRect(x: size.width - 36.0, y: 0.0, width: 36.0, height: 36.0))
        // Keep the thumbnail in place while extending the legacy panel upward.
        let topPadding: CGFloat = isLegacy ? 12.0 : 0.0
        let imageSize = (self.file?.dimensions?.cgSize ?? CGSize(width: 512.0, height: 512.0)).aspectFitted(CGSize(width: size.width - 48.0, height: size.height - topPadding - 16.0))
        let frame = CGRect(x: floor((size.width - imageSize.width) * 0.5), y: topPadding + floor((size.height - topPadding - imageSize.height) * 0.5), width: imageSize.width, height: imageSize.height)
        let apply = self.imageNode.asyncLayout()(TransformImageArguments(corners: ImageCorners(), imageSize: imageSize, boundingSize: imageSize, intrinsicInsets: .zero))
        apply()
        transition.updateFrame(node: self.imageNode, frame: frame)
    }
}
