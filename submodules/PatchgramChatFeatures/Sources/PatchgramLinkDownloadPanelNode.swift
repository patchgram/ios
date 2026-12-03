import Foundation
import UIKit
import Display
import PatchgramDesignCore
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ChatPresentationInterfaceState
import LegacyChatHeaderPanelComponent

public final class PatchgramLinkDownloadPanelNode: ChatTitleAccessoryPanelNode {
    private let peerId: EnginePeer.Id
    private let accountId: EnginePeer.Id
    private let backgroundNode = ASDisplayNode()
    private let separatorNode = ASDisplayNode()
    private let titleNode = ImmediateTextNode()
    private let subtitleNode = ImmediateTextNode()
    private let cancelButton = HighlightableButtonNode()
    private let progressBackgroundNode = ASDisplayNode()
    private let progressFillNode = ASDisplayNode()

    private var theme: PresentationTheme?
    private var validWidth: (width: CGFloat, leftInset: CGFloat, rightInset: CGFloat)?
    private var state: PatchgramLinkDownloadState?
    private let stateDisposable = MetaDisposable()

    public init(peerId: EnginePeer.Id, accountId: EnginePeer.Id) {
        self.accountId = accountId
        self.peerId = peerId
        self.backgroundNode.isLayerBacked = true
        self.separatorNode.isLayerBacked = true
        self.progressBackgroundNode.isLayerBacked = true
        self.progressFillNode.isLayerBacked = true
        self.titleNode.maximumNumberOfLines = 1
        self.subtitleNode.maximumNumberOfLines = 1

        super.init()

        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.subtitleNode)
        self.addSubnode(self.cancelButton)
        self.addSubnode(self.progressBackgroundNode)
        self.addSubnode(self.progressFillNode)
        self.addSubnode(self.separatorNode)

        self.cancelButton.addTarget(self, action: #selector(self.cancelPressed), forControlEvents: .touchUpInside)
        self.stateDisposable.set((PatchgramLinkDownloadManager.shared.state(for: peerId, accountId: accountId)
        |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.state = state
            self?.applyState()
        }))
    }

    deinit {
        self.stateDisposable.dispose()
    }

    @objc private func cancelPressed() {
        PatchgramLinkDownloadManager.shared.cancel(peerId: self.peerId, accountId: self.accountId)
    }

    private func byteString(_ bytes: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private func applyState() {
        guard let state = self.state, let theme = self.theme, let layout = self.validWidth else {
            return
        }
        let primaryColor = theme.rootController.navigationBar.primaryTextColor
        let secondaryColor = theme.rootController.navigationBar.secondaryTextColor
        let accentColor = theme.rootController.navigationBar.accentTextColor
        let title: String
        var subtitle: String
        // The service name is not translated — TikTok and X are product names. Counts are passed as
        // strings because %@ takes an object, and handing it an Int prints a pointer.
        if state.isPreview {
            title = patchgramLocalized("Extracting preview")
            subtitle = patchgramLocalizedFormat("%@ link", state.service.displayName)
        } else {
            title = state.total > 0
                ? patchgramLocalizedFormat("Downloading %@ (%@/%@)", state.service.displayName, "\(state.completed)", "\(state.total)")
                : patchgramLocalizedFormat("Downloading %@", state.service.displayName)
            if state.total == 0 {
                subtitle = patchgramLocalized("Resolving link...")
            } else if state.totalBytes > 0 {
                subtitle = "\(self.byteString(state.receivedBytes)) / \(self.byteString(state.totalBytes))"
            } else {
                subtitle = patchgramLocalized("Downloading media...")
            }
        }
        if state.queuedCount > 0 {
            subtitle += " · " + patchgramLocalizedFormat("Queued links: %@", "\(state.queuedCount)")
        }
        self.titleNode.attributedText = NSAttributedString(
            string: title,
            font: Font.medium(15.0),
            textColor: primaryColor
        )
        self.subtitleNode.attributedText = NSAttributedString(string: subtitle, font: Font.regular(13.0), textColor: secondaryColor)
        self.cancelButton.setImage(patchgramLinkDownloadCloseIcon(color: secondaryColor), for: [])

        let panelHeight: CGFloat = 56.0
        let leftInset = layout.leftInset + 12.0
        let buttonSize = CGSize(width: 30.0, height: 30.0)
        let cancelFrame = CGRect(
            origin: CGPoint(x: layout.width - layout.rightInset - 12.0 - buttonSize.width, y: floor((panelHeight - buttonSize.height) / 2.0)),
            size: buttonSize
        )
        self.cancelButton.frame = cancelFrame
        let textWidth = max(1.0, cancelFrame.minX - 10.0 - leftInset)
        let titleSize = self.titleNode.updateLayout(CGSize(width: textWidth, height: 20.0))
        let subtitleSize = self.subtitleNode.updateLayout(CGSize(width: textWidth, height: 18.0))
        let textTop = floor((panelHeight - titleSize.height - 2.0 - subtitleSize.height) / 2.0)
        self.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: textTop), size: titleSize)
        self.subtitleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: textTop + titleSize.height + 2.0), size: subtitleSize)

        let fraction: CGFloat
        if state.totalBytes > 0 {
            fraction = CGFloat(state.receivedBytes) / CGFloat(state.totalBytes)
        } else if state.total > 0 {
            fraction = CGFloat(state.completed) / CGFloat(state.total)
        } else {
            fraction = 0.0
        }
        let barHeight: CGFloat = 3.0
        let barY = panelHeight - barHeight
        self.progressBackgroundNode.backgroundColor = secondaryColor.withAlphaComponent(0.2)
        self.progressFillNode.backgroundColor = accentColor
        self.progressBackgroundNode.frame = CGRect(x: 0.0, y: barY, width: layout.width, height: barHeight)
        self.progressFillNode.frame = CGRect(x: 0.0, y: barY, width: floor(layout.width * max(0.0, min(1.0, fraction))), height: barHeight)
    }

    public override func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) -> LayoutResult {
        self.theme = interfaceState.theme
        self.validWidth = (width, leftInset, rightInset)
        let panelHeight: CGFloat = 56.0
        // Stock/New Design already sit inside HeaderPanelContainerComponent's Liquid Glass.
        // Only the old full-width bars should cover that surface with their own background.
        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        // Old Design: HeaderPanelContainerComponent already paints the navigation bar's blurred
        // backdrop behind every header panel; a fill of our own would turn it opaque grey.
        self.backgroundNode.isHidden = true
        self.separatorNode.isHidden = !isLegacyDesign
        self.backgroundNode.backgroundColor = interfaceState.theme.rootController.navigationBar.blurredBackgroundColor
        self.separatorNode.backgroundColor = interfaceState.theme.rootController.navigationBar.separatorColor
        self.backgroundNode.frame = CGRect(x: 0.0, y: 0.0, width: width, height: panelHeight)
        self.separatorNode.frame = CGRect(x: 0.0, y: panelHeight - UIScreenPixel, width: width, height: UIScreenPixel)
        self.applyState()
        return LayoutResult(backgroundHeight: panelHeight, insetHeight: panelHeight, hitTestSlop: 0.0)
    }
}

private func patchgramLinkDownloadCloseIcon(color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 24.0, height: 24.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(2.0)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: 7.0, y: 7.0))
        context.addLine(to: CGPoint(x: 17.0, y: 17.0))
        context.move(to: CGPoint(x: 17.0, y: 7.0))
        context.addLine(to: CGPoint(x: 7.0, y: 17.0))
        context.strokePath()
    })
}
