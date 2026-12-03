import Foundation
import UIKit
import Photos
import Display
import SwiftSignalKit
import AccountContext
import MediaEditor

/// The dark glass story media picker (the same one the story camera's gallery uses), narrowed to
/// picking a single still photo for the poster. Shared by the profile and chat list entry points.
public func presentStoryPosterPhotoPicker(context: AccountContext, parentController: ViewController) {
    var dismissPicker: (() -> Void)?
    let openPoster: (UIImage) -> Void = { [weak parentController] image in
        dismissPicker?()
        guard let parentController else {
            return
        }
        parentController.push(StoryPosterScreen(context: context, image: image))
    }

    let pickerController = context.sharedContext.makeStoryMediaPickerScreen(
        context: context,
        isDark: true,
        forCollage: false,
        selectionLimit: nil,
        getSourceRect: { return .zero },
        completion: { result, _, _, _, _, _ in
            if let asset = result as? PHAsset {
                let options = PHImageRequestOptions()
                options.deliveryMode = .highQualityFormat
                PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .default, options: options) { image, info in
                    // The manager may call back first with a degraded preview; the poster wants
                    // only the full-quality image.
                    if let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool, isDegraded {
                        return
                    }
                    if let image {
                        Queue.mainQueue().async {
                            openPoster(image)
                        }
                    }
                }
            } else if let draft = result as? MediaEditorDraft, !draft.isVideo {
                if let image = UIImage(contentsOfFile: draft.fullPath(engine: context.engine)) {
                    openPoster(image)
                }
            }
        },
        multipleCompletion: { _, _ in },
        dismissed: {},
        groupsPresented: {}
    )
    dismissPicker = { [weak pickerController] in
        pickerController?.dismiss(animated: true)
    }
    parentController.push(pickerController)
}
