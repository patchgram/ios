import Foundation
import UIKit
import Display
import PatchgramDesignCore
import AsyncDisplayKit
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import TelegramPresentationData
import ChatPresentationInterfaceState
import LegacyChatHeaderPanelComponent

// Patchgram: the in-chat "forwarding protected content" progress panel. It lives in the chat's
// header-panel stack (so it never overlaps pinned/ads/player) and shows the re-upload progress with
// pause/resume + cancel controls and a fill bar. Fixed height — it updates its own subviews from the
// PatchgramForwardManager state, so no chat re-layout is needed for progress ticks.
final class PatchgramForwardingPanelNode: ChatTitleAccessoryPanelNode {
    private let peerId: PeerId

    private let backgroundNode: ASDisplayNode
    private let separatorNode: ASDisplayNode
    private let titleNode: ImmediateTextNode
    private let subtitleNode: ImmediateTextNode
    private let pauseButton: HighlightableButtonNode
    private let cancelButton: HighlightableButtonNode
    private let progressBackgroundNode: ASDisplayNode
    private let progressFillNode: ASDisplayNode

    private var theme: PresentationTheme?
    private var validWidth: (width: CGFloat, leftInset: CGFloat, rightInset: CGFloat)?
    private var state: PatchgramForwardState?
    private let stateDisposable = MetaDisposable()

    init(peerId: PeerId) {
        self.peerId = peerId

        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.separatorNode = ASDisplayNode()
        self.separatorNode.isLayerBacked = true

        self.titleNode = ImmediateTextNode()
        self.titleNode.maximumNumberOfLines = 1
        self.subtitleNode = ImmediateTextNode()
        self.subtitleNode.maximumNumberOfLines = 1

        self.pauseButton = HighlightableButtonNode()
        self.cancelButton = HighlightableButtonNode()

        self.progressBackgroundNode = ASDisplayNode()
        self.progressBackgroundNode.isLayerBacked = true
        self.progressFillNode = ASDisplayNode()
        self.progressFillNode.isLayerBacked = true

        super.init()

        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.subtitleNode)
        self.addSubnode(self.pauseButton)
        self.addSubnode(self.cancelButton)
        self.addSubnode(self.progressBackgroundNode)
        self.addSubnode(self.progressFillNode)
        self.addSubnode(self.separatorNode)

        self.pauseButton.addTarget(self, action: #selector(self.pausePressed), forControlEvents: .touchUpInside)
        self.cancelButton.addTarget(self, action: #selector(self.cancelPressed), forControlEvents: .touchUpInside)

        self.stateDisposable.set((PatchgramForwardManager.shared.state(for: peerId)
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else {
                return
            }
            self.state = state
            self.applyState()
        }))
    }

    deinit {
        self.stateDisposable.dispose()
    }

    @objc private func pausePressed() {
        PatchgramForwardManager.shared.togglePause(peerId: self.peerId)
    }

    @objc private func cancelPressed() {
        PatchgramForwardManager.shared.cancel(peerId: self.peerId)
    }

    private func byteString(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        let kb = 1024.0
        let mb = kb * 1024.0
        let gb = mb * 1024.0
        func trim(_ value: Double, _ unit: String) -> String {
            if value >= 100 || value == value.rounded() {
                return "\(Int(value.rounded())) \(unit)"
            }
            return String(format: "%.1f %@", value, unit)
        }
        if b >= gb {
            return trim(b / gb, "GB")
        } else if b >= mb {
            return trim(b / mb, "MB")
        } else if b >= kb {
            return trim(b / kb, "KB")
        } else {
            return "\(Int(b)) B"
        }
    }

    private func applyState() {
        guard let theme = self.theme, let layout = self.validWidth else {
            return
        }
        let state = self.state ?? PatchgramForwardState(total: 0, completed: 0, totalBytes: 0, receivedBytes: 0, isPaused: false)

        let primaryColor = theme.rootController.navigationBar.primaryTextColor
        let secondaryColor = theme.rootController.navigationBar.secondaryTextColor
        let accentColor = theme.rootController.navigationBar.accentTextColor

        self.titleNode.attributedText = NSAttributedString(string: patchgramLocalizedFormat("Forwarding messages (%@/%@)", "\(state.completed)", "\(state.total)"), font: Font.medium(15.0), textColor: primaryColor)
        self.subtitleNode.attributedText = NSAttributedString(string: patchgramLocalizedFormat("Downloading content (%@/%@)", self.byteString(state.receivedBytes), self.byteString(state.totalBytes)), font: Font.regular(13.0), textColor: secondaryColor)

        self.pauseButton.setImage(patchgramForwardIcon(state.isPaused ? .play : .pause, color: accentColor), for: [])
        self.cancelButton.setImage(patchgramForwardIcon(.close, color: secondaryColor), for: [])

        let panelHeight: CGFloat = 56.0
        let width = layout.width
        let leftInset = layout.leftInset + 12.0
        let rightInset = layout.rightInset + 12.0

        let buttonSize = CGSize(width: 30.0, height: 30.0)
        let buttonSpacing: CGFloat = 4.0
        let cancelFrame = CGRect(origin: CGPoint(x: width - rightInset - buttonSize.width, y: floor((panelHeight - buttonSize.height) / 2.0)), size: buttonSize)
        let pauseFrame = CGRect(origin: CGPoint(x: cancelFrame.minX - buttonSpacing - buttonSize.width, y: cancelFrame.minY), size: buttonSize)
        self.cancelButton.frame = cancelFrame
        self.pauseButton.frame = pauseFrame

        let textRight = pauseFrame.minX - 10.0
        let textWidth = max(1.0, textRight - leftInset)
        let titleSize = self.titleNode.updateLayout(CGSize(width: textWidth, height: 20.0))
        let subtitleSize = self.subtitleNode.updateLayout(CGSize(width: textWidth, height: 18.0))
        let textBlockHeight = titleSize.height + 2.0 + subtitleSize.height
        let textTop = floor((panelHeight - textBlockHeight) / 2.0)
        self.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: textTop), size: titleSize)
        self.subtitleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: textTop + titleSize.height + 2.0), size: subtitleSize)

        // Bottom fill bar.
        let barHeight: CGFloat = 3.0
        let barY = panelHeight - barHeight
        self.progressBackgroundNode.backgroundColor = secondaryColor.withAlphaComponent(0.2)
        self.progressFillNode.backgroundColor = accentColor
        self.progressBackgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: barY), size: CGSize(width: width, height: barHeight))
        let fraction: CGFloat = state.totalBytes > 0 ? CGFloat(state.receivedBytes) / CGFloat(state.totalBytes) : 0.0
        self.progressFillNode.frame = CGRect(origin: CGPoint(x: 0.0, y: barY), size: CGSize(width: floor(width * max(0.0, min(1.0, fraction))), height: barHeight))
    }

    override func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) -> LayoutResult {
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
        self.backgroundNode.frame = CGRect(origin: .zero, size: CGSize(width: width, height: panelHeight))
        self.separatorNode.frame = CGRect(origin: CGPoint(x: 0.0, y: panelHeight - UIScreenPixel), size: CGSize(width: width, height: UIScreenPixel))

        self.applyState()

        return LayoutResult(backgroundHeight: panelHeight, insetHeight: panelHeight, hitTestSlop: 0.0)
    }
}

private enum PatchgramForwardIconKind {
    case pause
    case play
    case close
}

private func patchgramForwardIcon(_ kind: PatchgramForwardIconKind, color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 24.0, height: 24.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(2.0)
        context.setLineCap(.round)
        switch kind {
        case .pause:
            context.fill(CGRect(x: 7.0, y: 6.0, width: 3.0, height: 12.0))
            context.fill(CGRect(x: 14.0, y: 6.0, width: 3.0, height: 12.0))
        case .play:
            context.move(to: CGPoint(x: 8.0, y: 6.0))
            context.addLine(to: CGPoint(x: 8.0, y: 18.0))
            context.addLine(to: CGPoint(x: 18.0, y: 12.0))
            context.closePath()
            context.fillPath()
        case .close:
            context.move(to: CGPoint(x: 7.0, y: 7.0))
            context.addLine(to: CGPoint(x: 17.0, y: 17.0))
            context.strokePath()
            context.move(to: CGPoint(x: 17.0, y: 7.0))
            context.addLine(to: CGPoint(x: 7.0, y: 17.0))
            context.strokePath()
        }
    })
}
