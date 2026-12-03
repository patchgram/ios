import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import LegacyComponents
import MediaEditor
import TooltipUI

public let chatMediaEditorMuteButtonSize: CGFloat = 40.0
let chatMediaEditorMuteButtonLeftInset: CGFloat = 16.0
let chatMediaEditorMuteButtonHeaderGap: CGFloat = 34.0

public func chatMediaEditorMuteButtonIsVisible(isGallery: Bool, isVideo: Bool, isAnimation: Bool) -> Bool {
    return isGallery && isVideo && !isAnimation
}

public func chatMediaEditorMuteButtonFrame(headerFrame: CGRect, safeInsets: UIEdgeInsets, toolbarSide: ChatMediaEditorToolbarSide? = nil) -> CGRect {
    if toolbarSide != nil {
        let y = headerFrame.minY - chatMediaEditorMuteButtonHeaderGap - floor((chatMediaEditorVideoHeaderHeight - chatMediaEditorVideoScrubberPanelHeight) / 2.0)
        return CGRect(x: headerFrame.minX + chatMediaEditorMuteButtonLeftInset, y: y, width: chatMediaEditorMuteButtonSize, height: chatMediaEditorMuteButtonSize)
    }
    return CGRect(x: safeInsets.left + chatMediaEditorMuteButtonLeftInset, y: headerFrame.minY - chatMediaEditorMuteButtonHeaderGap, width: chatMediaEditorMuteButtonSize, height: chatMediaEditorMuteButtonSize)
}

/// Patchgram: the round-video button sits above the sound button (beside it next to the side tool column), as in the
/// legacy editor.
public func chatMediaEditorRoundButtonFrame(muteButtonFrame: CGRect, toolbarSide: ChatMediaEditorToolbarSide?) -> CGRect {
    if toolbarSide != nil {
        return muteButtonFrame.offsetBy(dx: muteButtonFrame.width + 5.0, dy: 0.0)
    }
    return muteButtonFrame.offsetBy(dx: 0.0, dy: -(muteButtonFrame.height + 5.0))
}

/// Patchgram: the sound button cycles sound, muted video, GIF, as the legacy editor's did; on a round video it leaves
/// round and takes the next step from the round's own sound.
public func chatMediaEditorNextVideoSound(muted: Bool, mode: PatchgramVideoSendMode) -> (muted: Bool, mode: PatchgramVideoSendMode) {
    let isGif = muted && mode == .standard
    let isSilent = muted && mode != .standard
    if isGif {
        return (muted: false, mode: PatchgramVideoSendMode.standard)
    } else if isSilent {
        return (muted: true, mode: PatchgramVideoSendMode.standard)
    } else {
        return (muted: true, mode: PatchgramVideoSendMode.mutedVideo)
    }
}

/// Patchgram: the round-video button. A round keeps a muted video's silence; a GIF turns back into a video with sound.
public func chatMediaEditorToggledRoundVideo(muted: Bool, mode: PatchgramVideoSendMode) -> (muted: Bool, mode: PatchgramVideoSendMode) {
    if mode == .round {
        let leftMode: PatchgramVideoSendMode = muted ? .mutedVideo : .standard
        return (muted: muted, mode: leftMode)
    }
    return (muted: mode == .mutedVideo && muted, mode: PatchgramVideoSendMode.round)
}

private let chatMediaEditorMuteButtonBackground: UIImage? = generateImage(CGSize(width: chatMediaEditorMuteButtonSize, height: chatMediaEditorMuteButtonSize), rotatedContext: { size, context in
    context.clear(CGRect(origin: .zero, size: size))
    context.setFillColor(UIColor(white: 0.0, alpha: 0.5).cgColor)
    context.fillEllipse(in: CGRect(origin: .zero, size: size))
})

extension ChatMediaEditorScreen.Node {
    var isCurrentVideoMuted: Bool {
        return self.subject.isVideo && self.mediaEditor.values.videoIsMuted
    }

    var isVideoScrubberShown: Bool {
        return self.playerState?.tracks.contains(where: { $0.id == 0 }) ?? false
    }

    var isMuteButtonVisible: Bool {
        return !self.isFilePreview && chatMediaEditorMuteButtonIsVisible(isGallery: self.isGallery, isVideo: self.subject.isVideo, isAnimation: self.pageModel.currentItem.isAnimation)
    }

    func updateMuteButton(layout: ContainerViewLayout, safeInsets: UIEdgeInsets, transition: ContainedViewLayoutTransition) {
        guard self.isMuteButtonVisible else {
            self.muteButton?.removeFromSuperview()
            self.muteButton = nil
            self.roundButton?.removeFromSuperview()
            self.roundButton = nil
            self.dismissMuteTooltip()
            return
        }
        let button: UIButton
        if let current = self.muteButton {
            button = current
        } else {
            button = UIButton(type: .custom)
            button.setBackgroundImage(chatMediaEditorMuteButtonBackground, for: .normal)
            button.addTarget(self, action: #selector(self.muteButtonPressed), for: .touchUpInside)
            self.muteButton = button
            self.view.insertSubview(button, aboveSubview: self.pagerView)
            button.frame = self.muteButtonFrame(layout: layout, safeInsets: safeInsets)
        }
        let sendMode = self.mediaEditor.values.patchgramVideoSendMode
        let muteIcon: UIImage?
        if !self.isCurrentVideoMuted {
            muteIcon = TGPhotoEditorInterfaceAssets.muteIcon()
        } else if sendMode == .standard {
            // GIF
            muteIcon = TGPhotoEditorInterfaceAssets.muteActiveIcon()
        } else {
            // A muted video (or a silent round video): the legacy editor's struck-out speaker.
            muteIcon = TGTintedImage(TGComponentsImageNamed("PhotoEditorMuteActive.png"), TGPhotoEditorInterfaceAssets.accentColor())
        }
        button.setImage(muteIcon, for: .normal)
        // VoiceOver: the video's sound as a toggle, as the story viewer's sound button reads.
        let soundToggle = ComponentAccessibility.toggleDefaults(isOn: !self.isCurrentVideoMuted)
        button.accessibilityLabel = self.context.sharedContext.currentPresentationData.with { $0 }.strings.VoiceOver_Stories_Sound
        button.accessibilityValue = soundToggle.value
        button.accessibilityTraits = soundToggle.traits
        let muteFrame = self.muteButtonFrame(layout: layout, safeInsets: safeInsets)
        transition.updateFrame(view: button, frame: muteFrame)
        let isHidden = !self.isVideoScrubberShown || self.activeTool != nil || self.isInterfaceHiddenBySwipe || self.isEditingCaption || (layout.inputHeight ?? 0.0) > 0.0 || self.isSending
        transition.updateAlpha(layer: button.layer, alpha: isHidden ? 0.0 : 1.0)
        button.isUserInteractionEnabled = !isHidden
        if isHidden {
            self.dismissMuteTooltip()
        }

        let roundButton: UIButton
        let roundFrame = chatMediaEditorRoundButtonFrame(muteButtonFrame: muteFrame, toolbarSide: self.toolbarSide(layout: layout))
        if let current = self.roundButton {
            roundButton = current
        } else {
            roundButton = UIButton(type: .custom)
            roundButton.setBackgroundImage(chatMediaEditorMuteButtonBackground, for: .normal)
            roundButton.addTarget(self, action: #selector(self.roundButtonPressed), for: .touchUpInside)
            self.roundButton = roundButton
            self.view.insertSubview(roundButton, aboveSubview: self.pagerView)
            roundButton.frame = roundFrame
        }
        roundButton.setImage(sendMode == .round ? TGPhotoEditorInterfaceAssets.telescopeActiveIcon() : TGPhotoEditorInterfaceAssets.telescopeIcon(), for: .normal)
        transition.updateFrame(view: roundButton, frame: roundFrame)
        transition.updateAlpha(layer: roundButton.layer, alpha: isHidden ? 0.0 : 1.0)
        roundButton.isUserInteractionEnabled = !isHidden
    }

    @objc func roundButtonPressed() {
        guard self.isMuteButtonVisible, self.activeTool == nil, !self.isSending, !self.isInvalidated else {
            return
        }
        let next = chatMediaEditorToggledRoundVideo(muted: self.mediaEditor.values.videoIsMuted, mode: self.mediaEditor.values.patchgramVideoSendMode)
        self.applyVideoSend(muted: next.muted, mode: next.mode)
        self.dismissMuteTooltip()
        self.requestLayout(transition: .immediate)
    }

    private func applyVideoSend(muted: Bool, mode: PatchgramVideoSendMode) {
        if self.mediaEditor.values.videoIsMuted != muted {
            self.mediaEditor.setVideoIsMuted(muted)
        }
        if self.mediaEditor.values.patchgramVideoSendMode != mode {
            self.mediaEditor.setPatchgramVideoSendMode(mode)
        }
    }

    private func muteButtonFrame(layout: ContainerViewLayout, safeInsets: UIEdgeInsets) -> CGRect {
        let toolbarMinY = chatMediaEditorBottomPanelFrame(size: layout.size, safeInsets: safeInsets, toolbarHeight: chatMediaEditorToolbarHeight).minY
        let toolbarSide = self.toolbarSide(layout: layout)
        let headerFrame = chatMediaEditorVideoHeaderFrame(size: layout.size, toolbarMinY: toolbarMinY, captionBaseHeight: self.captionPanelView?.baseHeight() ?? 0.0, safeInsets: safeInsets, toolbarSide: toolbarSide, reservedCorners: layout.reservedCorners)
        return chatMediaEditorMuteButtonFrame(headerFrame: headerFrame, safeInsets: safeInsets, toolbarSide: toolbarSide)
    }

    @objc func muteButtonPressed() {
        guard self.isMuteButtonVisible, self.activeTool == nil, !self.isSending, !self.isInvalidated else {
            return
        }
        let next = chatMediaEditorNextVideoSound(muted: self.mediaEditor.values.videoIsMuted, mode: self.mediaEditor.values.patchgramVideoSendMode)
        self.applyVideoSend(muted: next.muted, mode: next.mode)
        if next.muted && next.mode == .standard {
            // The tooltip says the video goes out as a GIF.
            self.mediaEditor.play()
            self.presentMuteTooltip()
        } else {
            self.dismissMuteTooltip()
        }
        self.requestLayout(transition: .immediate)
    }

    private func presentMuteTooltip() {
        guard let controller = self.controller, let button = self.muteButton, !controller.isDismissing, self.view.window != nil else {
            return
        }
        self.dismissMuteTooltip()
        let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
        let sourceRect = button.convert(button.bounds, to: nil)
        let tooltipController = TooltipScreen(
            account: self.context.account,
            sharedContext: self.context.sharedContext,
            text: .plain(text: strings.MediaPicker_VideoMuteDescription),
            balancedTextLayout: true,
            style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
            arrowStyle: .small,
            location: .point(sourceRect, .bottom),
            displayDuration: .default,
            inset: chatMediaEditorMuteButtonLeftInset,
            cornerRadius: 10.0,
            shouldDismissOnTouch: { _, _ in
                return .dismiss(consume: false)
            }
        )
        self.muteTooltipController = tooltipController
        self.context.sharedContext.presentGlobalController(tooltipController, nil)
    }

    func dismissMuteTooltip() {
        if let tooltipController = self.muteTooltipController {
            self.muteTooltipController = nil
            tooltipController.dismiss()
        }
    }
}
