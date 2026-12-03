import Foundation
import UIKit
import Display
import AppBundle

/// The app icon in use, drawn at the size and shape of a settings row icon. Falls back to the
/// bundled Patchgram mark when the icon has no preview image of its own — a name the app does not
/// know can only come from a build whose icon set has since changed.
public func patchgramCurrentAppIconSettingsImage(icons: [PresentationAppIcon], currentName: String?) -> UIImage? {
    let imageName: String?
    if let currentName {
        imageName = icons.first(where: { $0.name == currentName })?.imageName
    } else {
        imageName = icons.first(where: { $0.isDefault })?.imageName
    }
    guard let imageName, let image = UIImage(bundleImageName: imageName) else {
        return PresentationResourcesSettings.patchgram
    }
    let size = CGSize(width: 30.0, height: 30.0)
    return generateImage(size, contextGenerator: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        // The same rounded square the other settings icons are drawn in; an app icon arrives as a
        // full square and would otherwise be the one sharp-cornered tile in the list.
        let path = UIBezierPath(roundedRect: bounds, cornerRadius: 7.0)
        context.addPath(path.cgPath)
        context.clip()
        if let cgImage = image.cgImage {
            context.draw(cgImage, in: bounds)
        }
    })
}
