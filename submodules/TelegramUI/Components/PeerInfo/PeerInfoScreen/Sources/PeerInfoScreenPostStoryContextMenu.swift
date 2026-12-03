import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import ContextUI
import PatchgramDesignCore
import StoryPosterScreen

extension PeerInfoScreenNode {
    /// The long-press menu of the profile "+" (post story) button: the normal story flow plus
    /// the Patchgram "Story Poster" (one photo sliced into a grid of stories). A plain tap on
    /// the button still goes straight to the camera.
    func displayPostStoryContextMenu(source: ContextReferenceContentNode, gesture: ContextGesture?) {
        guard let controller = self.controller else {
            return
        }

        var items: [ContextMenuItem] = []
        var ignoreNextActions = false

        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.PeerInfo_MenuAddStories, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat List/AddStoryIcon"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, a in
            if ignoreNextActions {
                return
            }
            ignoreNextActions = true
            a(.default)

            if let self {
                self.headerNode.navigationButtonContainer.performAction?(.postStory, nil, nil)
            }
        })))

        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Poster from Photo"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Image"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, a in
            if ignoreNextActions {
                return
            }
            ignoreNextActions = true
            a(.default)

            if let self, let controller = self.controller {
                presentStoryPosterPhotoPicker(context: self.context, parentController: controller)
            }
        })))

        let contextController = makeContextController(
            presentationData: self.presentationData,
            source: .reference(PeerInfoContextReferenceContentSource(controller: controller, sourceNode: source)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: gesture
        )
        controller.presentInGlobalOverlay(contextController)
    }
}
