import Foundation
import UIKit
import AVFoundation
import SceneKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import ComponentFlow
import AccountContext
import RadialStatusNode
import UniversalMediaPlayer
import TelegramUniversalVideoContent
import AppBundle
import ShimmerEffect
import PatchgramDemoVideoCache

private let phoneSize = CGSize(width: 262.0, height: 539.0)
/// The height of the video box: the part of the screen the demo video fills (the rest is cut off by the page).
private let phoneVideoHeight: CGFloat = 354.0

/// The iPhone 18 Pro Max (Silver) photo mockup, resized so that its screen is exactly 952 px wide: 4x the 238 pt the
/// drawn frames' screens have, so every demo video keeps its width and its 238x354 pt box. The screen is a
/// transparent cutout at (54, 48), 952x2068 px; its aspect (0.4603) is the closest of the iPhone 18 mockups to the
/// videos' 238:515 (0.4621), so the box covers 354 of its 517 pt instead of 354 of 515 and no video needs recutting.
/// The bezel and the island are opaque and drawn over the video, but the screen's rectangle is not: its corners reach
/// past the bezel's rounded outer edge into the transparent area around the phone, so the screen's content is
/// clipped to a continuous rounded rect (`phoneMockup18ProMaxScreenCorner`) that lies under the bezel everywhere.
private let phoneMockup18ProMaxScale: CGFloat = 4.0
private let phoneMockup18ProMaxScreenFrame = CGRect(x: 54.0 / phoneMockup18ProMaxScale, y: 48.0 / phoneMockup18ProMaxScale, width: 952.0 / phoneMockup18ProMaxScale, height: 2068.0 / phoneMockup18ProMaxScale)
/// The screen clip: radius 31 pt (continuous) on the screen's rect grown by 2 pt, cut to the screen's rect. Checked pixel
/// by pixel against the asset: with a 2 pt outset any radius from 22 to 41 pt leaves no pixel outside the bezel and no
/// gap at the screen's edge, so 31 keeps a margin on both sides.
private let phoneMockup18ProMaxScreenCorner: (outset: CGFloat, radius: CGFloat) = (2.0, 31.0)
private var phoneMockup18ProMaxImage: UIImage? = {
    guard let path = getAppBundle().path(forResource: "PhoneDemoMockupIPhone18ProMaxSilver", ofType: "png"), let image = UIImage(contentsOfFile: path)?.cgImage else {
        return nil
    }
    return UIImage(cgImage: image, scale: phoneMockup18ProMaxScale, orientation: .up)
}()

private extension PhoneDemoComponent.Model {
    /// The phone's size and its screen's frame inside it, in points.
    var phoneGeometry: (size: CGSize, screenFrame: CGRect) {
        switch self {
        case .notch, .island:
            return (phoneSize, CGRect(origin: CGPoint(x: 12.0, y: 12.0), size: CGSize(width: phoneSize.width - 24.0, height: phoneSize.height - 24.0)))
        case .iPhone18ProMax:
            if let image = phoneMockup18ProMaxImage {
                return (image.size, phoneMockup18ProMaxScreenFrame)
            } else {
                return PhoneDemoComponent.Model.island.phoneGeometry
            }
        }
    }
}

private var phoneBorderImage = {
    return generateImage(phoneSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        
        context.setFillColor(UIColor(rgb: 0x000000, alpha: 0.5).cgColor)
        try? drawSvgPath(context, path: "M203.506,7.0 C211.281,0.0 217.844,0.0 223.221,0.439253 C228.851,0.899605 234.245,1.90219 239.377,4.51905 C247.173,8.49411 253.512,14.8369 257.484,22.6384 C260.099,27.7743 261.101,33.1718 261.561,38.8062 C262.0,44.1865 262.0,50.754 262.0,58.5351 V480.465 C262.0,488.246 262.0,494.813 261.561,500.194 C261.101,505.828 260.099,511.226 257.484,516.362 C253.512,524.163 247.173,530.506 239.377,534.481 C234.245,537.098 228.851,538.1 223.221,538.561 C217.844,539.0 211.281,539.0 203.506,539.0 H58.4942 C50.7185,539 44.1556,539.0 38.7791,538.561 C33.1486,538.1 27.7549,537.098 22.6226,534.481 C14.8265,530.506 8.48817,524.163 4.51589,516.362 C1.90086,511.226 0.898976,505.828 0.438946,500.194 C0.0,494.813 0.0,488.246 7.0,480.465 V58.5354 C0.0,50.7541 0.0,44.1866 0.438946,38.8062 C0.898976,33.1718 1.90086,27.7743 4.51589,22.6384 C8.48817,14.8369 14.8265,8.49411 22.6226,4.51905 C27.7549,1.90219 33.1486,0.899605 38.7791,0.439253 C44.1557,-0.0 50.7187,0.0 58.4945,7.0 H203.506 Z ")
        context.setBlendMode(.copy)
        context.fill(CGRect(origin: CGPoint(x: 43.0, y: UIScreenPixel), size: CGSize(width: 175.0, height: 8.0)))
        context.fill(CGRect(origin: CGPoint(x: UIScreenPixel, y: 43.0), size: CGSize(width: 8.0, height: 452.0)))
        
        context.setBlendMode(.clear)
        try? drawSvgPath(context, path: "M15.3737,28.1746 C12.1861,34.4352 12.1861,42.6307 12.1861,59.0217 V479.978 C12.1861,496.369 12.1861,504.565 15.3737,510.825 C18.1777,516.332 22.6518,520.81 28.1549,523.615 C34.4111,526.805 42.6009,526.805 58.9805,526.805 H203.02 C219.399,526.805 227.589,526.805 233.845,523.615 C239.348,520.81 243.822,516.332 246.626,510.825 C249.814,504.565 249.814,496.369 249.814,479.978 V59.0217 C249.814,42.6307 249.814,34.4352 246.626,28.1746 C243.822,22.6677 239.348,18.1904 233.845,15.3845 C227.589,12.1946 219.399,12.1946 203.02,12.1946 H58.9805 C42.6009,12.1946 34.4111,12.1946 28.1549,15.3845 C22.6518,18.1904 18.1777,22.6677 15.3737,28.1746 Z ")
        
        context.setBlendMode(.copy)
        context.setFillColor(UIColor.black.cgColor)
        try? drawSvgPath(context, path: "M222.923,4.08542 C217.697,3.65815 211.263,3.65823 203.378,3.65833 H58.6219 C50.7366,3.65823 44.3026,3.65815 39.0768,4.08542 C33.6724,4.52729 28.8133,5.46834 24.2823,7.77863 C17.1741,11.4029 11.395,17.1861 7.77325,24.2992 C5.46457,28.8334 4.52418,33.6959 4.08262,39.1041 C3.65565,44.3336 3.65573,50.7721 3.65583,58.6628 V480.337 C3.65573,488.228 3.65565,494.666 4.08262,499.896 C4.52418,505.304 5.46457,510.167 7.77325,514.701 C11.395,521.814 17.1741,527.597 24.2823,531.221 C28.8133,533.532 33.6724,534.473 39.0768,534.915 C44.3028,535.342 50.737,535.342 58.6226,535.342 H203.377 C211.263,535.342 217.697,535.342 222.923,534.915 C228.328,534.473 233.187,533.532 237.718,531.221 C244.826,527.597 250.605,521.814 254.227,514.701 C256.535,510.167 257.476,505.304 257.917,499.896 C258.344,494.667 258.344,488.228 258.344,480.338 V58.6617 C258.344,50.7714 258.344,44.3333 257.917,39.1041 C257.476,33.6959 256.535,28.8334 254.227,24.2992 C250.605,17.1861 244.826,11.4029 237.718,7.77863 C233.187,5.46834 228.328,4.52729 222.923,4.08542 Z ")
        
        context.setBlendMode(.clear)
        try? drawSvgPath(context, path: "M12.1861,59.0217 C12.1861,42.6306 12.1861,34.4351 15.3737,28.1746 C18.1777,22.6676 22.6519,18.1904 28.1549,15.3844 C34.4111,12.1945 42.6009,12.1945 58.9805,12.1945 H76.6868 L76.8652,12.1966 C78.1834,12.2201 79.0316,12.4428 79.7804,12.8418 C80.5733,13.2644 81.1963,13.8848 81.6226,14.6761 C81.9735,15.3276 82.1908,16.0553 82.2606,17.1064 C82.3128,22.5093 82.9306,24.5829 84.0474,26.6727 C85.2157,28.8587 86.9301,30.5743 89.1145,31.7434 C91.299,32.9124 93.4658,33.535 99.441,33.535 H162.561 C168.537,33.535 170.703,32.9124 172.888,31.7434 C175.072,30.5743 176.787,28.8587 177.955,26.6727 C179.072,24.5829 179.69,22.5093 179.742,17.1051 C179.812,16.0553 180.029,15.3276 180.38,14.6761 C180.806,13.8848 181.429,13.2644 182.222,12.8418 C182.971,12.4428 183.819,12.2201 185.137,12.1966 L185.316,12.1945 H203.02 C219.399,12.1945 227.589,12.1945 233.845,15.3844 C239.348,18.1904 243.822,22.6676 246.626,28.1746 C249.814,34.4351 249.814,42.6306 249.814,59.0217 V479.978 C249.814,496.369 249.814,504.565 246.626,510.825 C243.822,516.332 239.348,520.81 233.845,523.615 C227.589,526.805 219.399,526.805 203.02,526.805 H58.9805 C42.6009,526.805 34.4111,526.805 28.1549,523.615 C22.6519,520.81 18.1777,516.332 15.3737,510.825 C12.1861,504.565 12.1861,496.369 12.1861,479.978 V59.0217 Z ")
    })
}()

private var phoneBorderImage14 = {
    return generateImage(phoneSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        
        context.setFillColor(UIColor(rgb: 0x000000, alpha: 0.5).cgColor)
        try? drawSvgPath(context, path: "M203.506,7.0 C211.281,0.0 217.844,0.0 223.221,0.439253 C228.851,0.899605 234.245,1.90219 239.377,4.51905 C247.173,8.49411 253.512,14.8369 257.484,22.6384 C260.099,27.7743 261.101,33.1718 261.561,38.8062 C262.0,44.1865 262.0,50.754 262.0,58.5351 V480.465 C262.0,488.246 262.0,494.813 261.561,500.194 C261.101,505.828 260.099,511.226 257.484,516.362 C253.512,524.163 247.173,530.506 239.377,534.481 C234.245,537.098 228.851,538.1 223.221,538.561 C217.844,539.0 211.281,539.0 203.506,539.0 H58.4942 C50.7185,539 44.1556,539.0 38.7791,538.561 C33.1486,538.1 27.7549,537.098 22.6226,534.481 C14.8265,530.506 8.48817,524.163 4.51589,516.362 C1.90086,511.226 0.898976,505.828 0.438946,500.194 C0.0,494.813 0.0,488.246 7.0,480.465 V58.5354 C0.0,50.7541 0.0,44.1866 0.438946,38.8062 C0.898976,33.1718 1.90086,27.7743 4.51589,22.6384 C8.48817,14.8369 14.8265,8.49411 22.6226,4.51905 C27.7549,1.90219 33.1486,0.899605 38.7791,0.439253 C44.1557,-0.0 50.7187,0.0 58.4945,7.0 H203.506 Z ")
        context.setBlendMode(.copy)
        context.fill(CGRect(origin: CGPoint(x: 43.0, y: UIScreenPixel), size: CGSize(width: 175.0, height: 8.0)))
        context.fill(CGRect(origin: CGPoint(x: UIScreenPixel, y: 43.0), size: CGSize(width: 8.0, height: 452.0)))
        
        context.setBlendMode(.clear)
        try? drawSvgPath(context, path: "M15.3737,28.1746 C12.1861,34.4352 12.1861,42.6307 12.1861,59.0217 V479.978 C12.1861,496.369 12.1861,504.565 15.3737,510.825 C18.1777,516.332 22.6518,520.81 28.1549,523.615 C34.4111,526.805 42.6009,526.805 58.9805,526.805 H203.02 C219.399,526.805 227.589,526.805 233.845,523.615 C239.348,520.81 243.822,516.332 246.626,510.825 C249.814,504.565 249.814,496.369 249.814,479.978 V59.0217 C249.814,42.6307 249.814,34.4352 246.626,28.1746 C243.822,22.6677 239.348,18.1904 233.845,15.3845 C227.589,12.1946 219.399,12.1946 203.02,12.1946 H58.9805 C42.6009,12.1946 34.4111,12.1946 28.1549,15.3845 C22.6518,18.1904 18.1777,22.6677 15.3737,28.1746 Z ")
        
        context.setBlendMode(.copy)
        context.setFillColor(UIColor.black.cgColor)
        try? drawSvgPath(context, path: "M222.923,4.08542 C217.697,3.65815 211.263,3.65823 203.378,3.65833 H58.6219 C50.7366,3.65823 44.3026,3.65815 39.0768,4.08542 C33.6724,4.52729 28.8133,5.46834 24.2823,7.77863 C17.1741,11.4029 11.395,17.1861 7.77325,24.2992 C5.46457,28.8334 4.52418,33.6959 4.08262,39.1041 C3.65565,44.3336 3.65573,50.7721 3.65583,58.6628 V480.337 C3.65573,488.228 3.65565,494.666 4.08262,499.896 C4.52418,505.304 5.46457,510.167 7.77325,514.701 C11.395,521.814 17.1741,527.597 24.2823,531.221 C28.8133,533.532 33.6724,534.473 39.0768,534.915 C44.3028,535.342 50.737,535.342 58.6226,535.342 H203.377 C211.263,535.342 217.697,535.342 222.923,534.915 C228.328,534.473 233.187,533.532 237.718,531.221 C244.826,527.597 250.605,521.814 254.227,514.701 C256.535,510.167 257.476,505.304 257.917,499.896 C258.344,494.667 258.344,488.228 258.344,480.338 V58.6617 C258.344,50.7714 258.344,44.3333 257.917,39.1041 C257.476,33.6959 256.535,28.8334 254.227,24.2992 C250.605,17.1861 244.826,11.4029 237.718,7.77863 C233.187,5.46834 228.328,4.52729 222.923,4.08542 Z ")
        
        context.setBlendMode(.clear)
        try? drawSvgPath(context, path: "M12.1861,59.0217 C12.1861,42.6306 12.1861,34.4351 15.3737,28.1746 C18.1777,22.6676 22.6519,18.1904 28.1549,15.3844 C34.4111,12.1945 42.6009,12.1945 58.9805,12.1945 H76.6868 H162.561 L185.316,12.1945 H203.02 C219.399,12.1945 227.589,12.1945 233.845,15.3844 C239.348,18.1904 243.822,22.6676 246.626,28.1746 C249.814,34.4351 249.814,42.6306 249.814,59.0217 V479.978 C249.814,496.369 249.814,504.565 246.626,510.825 C243.822,516.332 239.348,520.81 233.845,523.615 C227.589,526.805 219.399,526.805 203.02,526.805 H58.9805 C42.6009,526.805 34.4111,526.805 28.1549,523.615 C22.6519,520.81 18.1777,516.332 15.3737,510.825 C12.1861,504.565 12.1861,496.369 12.1861,479.978 V59.0217 Z ")
        
        context.setBlendMode(.copy)
        
        let islandSize = CGSize(width: 76.0, height: 23.0)
        let island = UIBezierPath(roundedRect: CGRect(origin: CGPoint(x: floor((size.width - islandSize.width) / 2.0), y: 17.0), size: islandSize), cornerRadius: islandSize.height / 2.0)
        context.addPath(island.cgPath)
        context.fillPath()
    })
}()

private var phoneBorderMaskImage = {
    generateImage(phoneSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(2.0)
        
        context.translateBy(x: 12.0, y: 12.0 - UIScreenPixel)
        
        try? drawSvgPath(context, path: "M1.17188,47.3156 C1.17188,39.1084 1.17265,33.013 1.56706,28.1857 C1.96052,23.3701 2.74071,19.9044 4.25094,16.9404 C6.95936,11.6248 11.2811,7.30311 16.5966,4.59469 C19.5606,3.08446 23.0263,2.30427 27.842,1.91081 C32.6693,1.5164 38.7646,1.51562 46.9719,1.51562 H64.6745 H64.6803 L64.8409,1.51754 C64.8419,1.51756 64.8429,1.51758 64.8439,1.5176 C66.0418,1.53925 66.7261,1.73731 67.3042,2.04519 L67.7736,1.16377 L67.3042,2.04519 C67.9232,2.37486 68.4036,2.8529 68.7364,3.47024 C69.0069,3.97209 69.1915,4.54972 69.2551,5.46352 C69.3102,10.9333 69.9419,13.1793 71.16,15.457 C72.4216,17.816 74.2789,19.6733 76.6379,20.9349 C79.0269,22.2126 81.3803,22.8438 87.4372,22.8438 H150.565 C156.622,22.8438 158.976,22.2126 161.364,20.9349 C163.723,19.6733 165.581,17.816 166.842,15.457 C168.061,13.1793 168.692,10.9334 168.747,5.46231 C168.811,4.54985 168.995,3.97217 169.266,3.47025 C169.599,2.8529 170.079,2.37486 170.698,2.04519 C171.276,1.7373 171.961,1.53925 173.159,1.5176 C173.16,1.51758 173.161,1.51756 173.162,1.51754 L173.322,1.51562 H173.328 H191.028 C199.235,1.51562 205.331,1.5164 210.158,1.91081 C214.974,2.30427 218.439,3.08446 221.403,4.59469 C226.719,7.30311 231.041,11.6248 233.749,16.9404 C235.259,19.9044 236.039,23.3701 236.433,28.1857 C236.827,33.013 236.828,39.1084 236.828,47.3156 V468.028 C236.828,476.235 236.827,482.331 236.433,487.158 C236.039,491.974 235.259,495.439 233.749,498.403 C231.041,503.719 226.719,508.041 221.403,510.749 C218.439,512.259 214.974,513.039 210.158,513.433 C205.331,513.827 199.235,513.828 191.028,513.828 H46.9719 C38.7646,513.828 32.6693,513.827 27.842,513.433 C23.0263,513.039 19.5606,512.259 16.5966,510.749 C11.2811,508.041 6.95936,503.719 4.25094,498.403 C2.74071,495.439 1.96052,491.974 1.56706,487.158 C1.17265,482.331 1.17188,476.235 1.17188,468.028 V47.3156 S ")
    })
}()

private var phoneBorderMaskImage14 = {
    generateImage(phoneSize, rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(2.0)
        
        context.translateBy(x: 12.0, y: 12.0 - UIScreenPixel)
        
        try? drawSvgPath(context, path: "  M1.17188,47.3156 C1.17188,39.1084 1.17265,33.013 1.56706,28.1857 C1.96052,23.3701 2.74071,19.9044 4.25094,16.9404 C6.95936,11.6248 11.2811,7.30311 16.5966,4.59469 C19.5606,3.08446 23.0263,2.30427 27.842,1.91081 C32.6693,1.5164 38.7646,1.51562 46.9719,1.51562 H64.6745 H64.6803 L64.8409,1.51754 L173.322,1.51562 H173.328 H191.028 C199.235,1.51562 205.331,1.5164 210.158,1.91081 C214.974,2.30427 218.439,3.08446 221.403,4.59469 C226.719,7.30311 231.041,11.6248 233.749,16.9404 C235.259,19.9044 236.039,23.3701 236.433,28.1857 C236.827,33.013 236.828,39.1084 236.828,47.3156 V468.028 C236.828,476.235 236.827,482.331 236.433,487.158 C236.039,491.974 235.259,495.439 233.749,498.403 C231.041,503.719 226.719,508.041 221.403,510.749 C218.439,512.259 214.974,513.039 210.158,513.433 C205.331,513.827 199.235,513.828 191.028,513.828 H46.9719 C38.7646,513.828 32.6693,513.827 27.842,513.433 C23.0263,513.039 19.5606,512.259 16.5966,510.749 C11.2811,508.041 6.95936,503.719 4.25094,498.403 C2.74071,495.439 1.96052,491.974 1.56706,487.158 C1.17265,482.331 1.17188,476.235 1.17188,468.028 V47.3156 S ")
    })
}()

private var starMaskImage = {
    return generateImage(CGSize(width: 88.0, height: 84.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
      
        context.setFillColor(UIColor.white.cgColor)
        
        try? drawSvgPath(context, path: "M41.7419,71.1897 L22.1639,83.1833 C20.1282,84.4304 17.4669,83.7911 16.2198,81.7553 C15.6107,80.7611 15.4291,79.5629 15.7162,78.4328 L18.7469,66.504 C19.8409,62.1979 22.7876,58.5983 26.7928,56.6754 L48.1514,46.4207 C49.1472,45.9426 49.5668,44.7479 49.0887,43.7521 C48.7016,42.9457 47.826,42.4945 46.9446,42.6471 L23.1697,46.7631 C18.3368,47.5998 13.3807,46.2653 9.62146,43.1149 L2.11077,36.8207 C0.28097,35.2873 0.0407101,32.5609 1.57413,30.7311 C2.31994,29.8411 3.39241,29.2886 4.55001,29.198 L27.4974,27.4022 C29.1186,27.2753 30.5314,26.2494 31.1537,24.747 L40.0064,3.37722 C40.9201,1.17161 43.4488,0.124313 45.6544,1.03801 C46.7135,1.47673 47.5549,2.31816 47.9936,3.37722 L56.8463,24.747 C57.4686,26.2494 58.8815,27.2753 60.5026,27.4022 L83.5761,29.2079 C85.9562,29.3942 87.7347,31.4746 87.5484,33.8547 C87.4588,34.9997 86.9172,36.0619 86.0433,36.807 L68.4461,51.809 C67.2073,52.8651 66.6669,54.5275 67.0478,56.1102 L72.4577,78.5841 C73.0165,80.9052 71.5878,83.2397 69.2667,83.7985 C68.1515,84.0669 66.9752,83.8811 65.997,83.2818 L46.2581,71.1897 C44.8724,70.3408 43.1277,70.3408 41.7419,71.1897 Z ")
    })
}()

private final class PhoneView: UIView {
    let contentContainerView: UIView
    
    let overlayView: UIView
    let borderView: UIImageView
    /// Clips the screen's content to the mockup's screen shape (photo mockups only).
    private var screenMaskView: UIView?
    
    let backShimmerView: UIView
    let backShimmerEffectView: ShimmerEffectForegroundView
    let backShimmerFadeView: UIView
    
    let frontShimmerView: UIView
    let shimmerEffectView: ShimmerEffectForegroundView
    let shimmerMaskView: UIView
    let shimmerBorderView: UIImageView
    let shimmerStarView: UIImageView
    
    fileprivate var videoNode: UniversalVideoNode?
    private var scaledVideoView: PhoneDemoScaledVideoView?
    /// The phone's on-screen scale (PhoneDemoComponent scales the whole phone to the page width).
    var displayScale: CGFloat = 1.0 {
        didSet {
            if self.displayScale != oldValue {
                self.setNeedsLayout()
            }
        }
    }
    
    var playbackStatus: Signal<MediaPlayerStatus?, NoError> {
        return self.playbackStatusPromise.get()
    }
    private var playbackStatusPromise = ValuePromise<MediaPlayerStatus?>(nil)
    private var playbackStatusValue: MediaPlayerStatus?
    private var statusDisposable = MetaDisposable()
    
    var screenRotation: CGFloat = 0.0 {
        didSet {
            if self.screenRotation > 0.0 {
                self.overlayView.backgroundColor = .white
            } else {
                self.overlayView.backgroundColor = .black
            }
            self.overlayView.alpha = self.screenRotation > 0.0 ? self.screenRotation * 0.5 : self.screenRotation * -1.0
        }
    }
    
    var model: PhoneDemoComponent.Model = .notch {
        didSet {
            if self.model != oldValue {
                switch self.model {
                case .notch:
                    self.borderView.image = phoneBorderImage
                    self.shimmerBorderView.image = phoneBorderMaskImage
                case .island:
                    self.borderView.image = phoneBorderImage14
                    self.shimmerBorderView.image = phoneBorderMaskImage14
                case .iPhone18ProMax:
                    if let image = phoneMockup18ProMaxImage {
                        self.borderView.image = image
                        // The loading shimmer runs over the mockup's opaque frame (its alpha is the mask).
                        self.shimmerBorderView.image = image
                    } else {
                        self.borderView.image = phoneBorderImage14
                        self.shimmerBorderView.image = phoneBorderMaskImage14
                    }
                }
                if case .iPhone18ProMax = self.model, phoneMockup18ProMaxImage != nil {
                    let screenMaskView = UIView()
                    screenMaskView.backgroundColor = .black
                    screenMaskView.layer.cornerRadius = phoneMockup18ProMaxScreenCorner.radius
                    screenMaskView.layer.cornerCurve = .continuous
                    self.screenMaskView = screenMaskView
                    self.contentContainerView.mask = screenMaskView
                } else if self.screenMaskView != nil {
                    self.screenMaskView = nil
                    self.contentContainerView.mask = nil
                }
                self.setNeedsLayout()
            }
        }
    }
    
    override init(frame: CGRect) {
        self.contentContainerView = UIView()
        self.contentContainerView.clipsToBounds = true
        self.contentContainerView.backgroundColor = .darkGray
        self.contentContainerView.layer.cornerRadius = 10.0
        self.contentContainerView.layer.allowsGroupOpacity = true
        
        self.overlayView = UIView()
        self.overlayView.backgroundColor = .black
        
        self.borderView = UIImageView(image: phoneBorderImage)
            
        self.shimmerMaskView = UIView()
        self.shimmerBorderView = UIImageView(image: phoneBorderMaskImage)
        self.shimmerStarView = UIImageView(image: starMaskImage)
        self.shimmerStarView.alpha = 0.7
        
        self.backShimmerView = UIView()
        self.backShimmerView.alpha = 0.0
        
        self.backShimmerEffectView = ShimmerEffectForegroundView()
        self.backShimmerFadeView = UIView()
        self.backShimmerFadeView.backgroundColor = UIColor(rgb: 0x000000, alpha: 0.2)
        
        self.frontShimmerView = UIView()
        self.frontShimmerView.alpha = 0.0
        self.shimmerEffectView = ShimmerEffectForegroundView()
        
        super.init(frame: frame)
        
        self.addSubview(self.contentContainerView)
        self.contentContainerView.addSubview(self.overlayView)
        self.contentContainerView.addSubview(self.backShimmerView)
        self.addSubview(self.borderView)
        self.addSubview(self.frontShimmerView)
        
        self.backShimmerView.addSubview(self.backShimmerFadeView)
        self.backShimmerView.addSubview(self.backShimmerEffectView)
        
        self.shimmerMaskView.addSubview(self.shimmerBorderView)
        self.shimmerMaskView.addSubview(self.shimmerStarView)
        
        self.frontShimmerView.mask = self.shimmerMaskView
        self.frontShimmerView.addSubview(self.shimmerEffectView)
        
        self.backShimmerEffectView.update(backgroundColor: .clear, foregroundColor: UIColor.white.withAlphaComponent(0.45), gradientSize: 32.0, globalTimeOffset: true, duration: 4.0, horizontal: true)
        self.backShimmerEffectView.layer.compositingFilter = "overlayBlendMode"
        
        self.shimmerEffectView.update(backgroundColor: .clear, foregroundColor: UIColor.white.withAlphaComponent(0.5), gradientSize: 16.0, globalTimeOffset: true, duration: 4.0, horizontal: true)
        self.shimmerEffectView.layer.compositingFilter = "overlayBlendMode"
    }
    
    deinit {
        self.statusDisposable.dispose()
    }
    
    private var position: PhoneDemoComponent.Position = .top
    
    func setup(context: AccountContext, videoFile: TelegramMediaFile?, position: PhoneDemoComponent.Position, videoRendering: PhoneDemoComponent.VideoRendering) {
        self.position = position
        
        guard self.videoNode == nil, self.scaledVideoView == nil, let file = videoFile else {
            return
        }
        
        if case .decodedAtDisplaySize = videoRendering {
            self.contentContainerView.backgroundColor = .clear
            let scaledVideoView = PhoneDemoScaledVideoView(context: context, file: file)
            scaledVideoView.readyUpdated = { [weak self] in
                self?.updatePlaybackStatus()
            }
            self.scaledVideoView = scaledVideoView
            self.contentContainerView.insertSubview(scaledVideoView, at: 0)
            self.setNeedsLayout()
            return
        }
        
        self.contentContainerView.backgroundColor = .clear
                
        let videoContent = NativeVideoContent(
            id: .message(1, EngineMedia.Id(namespace: 0, id: Int64.random(in: 0..<Int64.max))),
            userLocation: .other,
            fileReference: .standalone(media: file),
            streamVideo: .conservative,
            loopVideo: true,
            enableSound: false,
            fetchAutomatically: true,
            onlyFullSizeThumbnail: false,
            continuePlayingWithoutSoundOnLostAudioSession: false,
            placeholderColor: .darkGray,
            hintDimensions: CGSize(width: 1170, height: 1754),
            storeAfterDownload: nil
        )
        let videoNode = UniversalVideoNode(context: context, postbox: context.account.postbox, audioSession: context.sharedContext.mediaManager.audioSession, manager: context.sharedContext.mediaManager.universalVideoManager, decoration: VideoDecoration(), content: videoContent, priority: .embedded)
        videoNode.canAttachContent = true
        self.videoNode = videoNode
        
        let status = videoNode.status
        |> mapToSignal { status -> Signal<MediaPlayerStatus?, NoError> in
            var isLoading = false
            if let status = status {
                if case .buffering = status.status {
                    isLoading = true
                } else if status.duration.isZero {
                    isLoading = true
                }
            }
            if isLoading {
                return .single(status) |> delay(0.6, queue: Queue.mainQueue())
            } else {
                return .single(status)
            }
        }
        
        self.statusDisposable.set((status |> deliverOnMainQueue).start(next: { [weak self] status in
            if let strongSelf = self {
                strongSelf.playbackStatusValue = status
                strongSelf.playbackStatusPromise.set(status)
                strongSelf.updatePlaybackStatus()
            }
        }))
                
        self.contentContainerView.insertSubview(videoNode.view, at: 0)
        
        videoNode.pause()
        
        self.setNeedsLayout()
    }
    
    private func updatePlaybackStatus() {
        var isDisplayingProgress = false
        if let scaledVideoView = self.scaledVideoView {
            isDisplayingProgress = !scaledVideoView.isReady
        } else if let playbackStatus = self.playbackStatusValue {
            if case .buffering = playbackStatus.status {
                isDisplayingProgress = true
            } else if playbackStatus.status == .playing {
                isDisplayingProgress = playbackStatus.duration.isZero
            }
        } else {
            isDisplayingProgress = true
        }
        
        let targetAlpha = isDisplayingProgress ? 1.0 : 0.0
        if self.frontShimmerView.alpha != targetAlpha {
            let sourceAlpha = self.frontShimmerView.alpha
            self.frontShimmerView.alpha = targetAlpha
            self.frontShimmerView.layer.animateAlpha(from: sourceAlpha, to: targetAlpha, duration: 0.2)
            
            self.backShimmerView.alpha = targetAlpha
            self.backShimmerView.layer.animateAlpha(from: sourceAlpha, to: targetAlpha, duration: 0.2)
        }
    }
    
    private var isPlaying = false
    func play() {
        if let scaledVideoView = self.scaledVideoView {
            scaledVideoView.play()
        }
        if let videoNode = self.videoNode, !self.isPlaying {
            self.isPlaying = true
            videoNode.play()
        }
    }
    
    func reset() {
        if let scaledVideoView = self.scaledVideoView {
            scaledVideoView.stop()
        }
        if let videoNode = self.videoNode {
            self.isPlaying = false
            videoNode.pause()
            videoNode.seek(0.0)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        if let phoneImage = self.borderView.image {
            let phoneBounds = CGRect(origin: .zero, size: phoneImage.size)
            self.borderView.frame = phoneBounds
            
            self.contentContainerView.frame = self.model.phoneGeometry.screenFrame
            self.overlayView.frame = self.contentContainerView.bounds
            if let screenMaskView = self.screenMaskView {
                screenMaskView.frame = self.contentContainerView.bounds.insetBy(dx: -phoneMockup18ProMaxScreenCorner.outset, dy: -phoneMockup18ProMaxScreenCorner.outset)
            }

            let videoSize = CGSize(width: self.contentContainerView.frame.width, height: phoneVideoHeight)
            if let videoNode = self.videoNode {
                videoNode.view.frame = CGRect(origin: CGPoint(x: 0.0, y: self.position == .top ? 0.0 : self.contentContainerView.frame.height - videoSize.height), size: videoSize)
                videoNode.updateLayout(size: videoSize, transition: .immediate)
            }
            if let scaledVideoView = self.scaledVideoView {
                scaledVideoView.frame = CGRect(origin: CGPoint(x: 0.0, y: self.position == .top ? 0.0 : self.contentContainerView.frame.height - videoSize.height), size: videoSize)
                let pixelScale = self.displayScale * UIScreen.main.scale
                scaledVideoView.updateDisplayPixelSize(CGSize(width: videoSize.width * pixelScale, height: videoSize.height * pixelScale))
            }
            
            self.backShimmerView.frame = phoneBounds.insetBy(dx: -12.0, dy: -12.0)
            self.backShimmerEffectView.frame = phoneBounds
            self.backShimmerFadeView.frame = phoneBounds
            
            self.frontShimmerView.frame = phoneBounds
            self.shimmerEffectView.frame = phoneBounds
            self.shimmerMaskView.frame = phoneBounds
            self.shimmerBorderView.frame = phoneBounds
            
            self.backShimmerEffectView.updateAbsoluteRect(CGRect(origin: CGPoint(x: phoneBounds.width * 8.0, y: 0.0), size: phoneBounds.size), within: CGSize(width: phoneBounds.width * 17.0, height: phoneBounds.height))
            self.shimmerEffectView.updateAbsoluteRect(CGRect(origin: CGPoint(x: phoneBounds.width * 8.0, y: 0.0), size: phoneBounds.size), within: CGSize(width: phoneBounds.width * 17.0, height: phoneBounds.height))
            
            let notchHeight: CGFloat = 20.0
            if let starImage = self.shimmerStarView.image {
                let starSize = starImage.size
                self.shimmerStarView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((phoneImage.size.width - starSize.width) / 2.0), y: self.position == .top ? notchHeight + floor((videoSize.height - notchHeight - starSize.height) / 2.0) : self.contentContainerView.frame.height - videoSize.height + floor((videoSize.height - starSize.height) / 2.0)), size: starSize)
            }
        }
    }
}

protocol PhoneDemoDecorationView: UIView {
    func setVisible(_ visible: Bool)
    func resetAnimation()
}

public final class PhoneDemoComponent: Component {
    public typealias EnvironmentType = DemoPageEnvironment
    
    public enum Position {
        case top
        case bottom
    }
    
    public enum BackgroundDecoration {
        case none
        case dataRain
        case swirlStars
        case fasterStars
        case badgeStars
        case emoji
        case hello
        case tag
        case business
        case todo
    }
    
    public enum Model {
        case notch
        case island
        /// A photo mockup of the iPhone 18 Pro Max (Silver), used by Patchgram's usage example sheet.
        case iPhone18ProMax
    }
    
    /// How the video is decoded. `.standard` plays it through the app's media player at the file's own size.
    /// `.decodedAtDisplaySize` has the system decoder hand over frames at the size the phone shows them, at the
    /// file's own frame rate: for full-resolution screen recordings, whose full-size frames (5.6 MB each at
    /// 1284x2778) the player would otherwise queue a dozen of, and for Premium "What's Included", whose pager
    /// keeps several pages' players alive at once.
    public enum VideoRendering: Equatable {
        case standard
        case decodedAtDisplaySize
    }
    
    let context: AccountContext
    let position: Position
    let model: Model
    let videoFile: TelegramMediaFile?
    let decoration: BackgroundDecoration
    let videoRendering: VideoRendering
    
    public init(
        context: AccountContext,
        position: PhoneDemoComponent.Position,
        model: Model = .notch,
        videoFile: TelegramMediaFile?,
        decoration: BackgroundDecoration = .none,
        videoRendering: VideoRendering = .standard
    ) {
        self.context = context
        self.position = position
        self.model = model
        self.videoFile = videoFile
        self.decoration = decoration
        self.videoRendering = videoRendering
    }
    
    public static func ==(lhs: PhoneDemoComponent, rhs: PhoneDemoComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.position != rhs.position {
            return false
        }
        if lhs.model != rhs.model {
            return false
        }
        if lhs.videoFile != rhs.videoFile {
            return false
        }
        if lhs.decoration != rhs.decoration {
            return false
        }
        if lhs.videoRendering != rhs.videoRendering {
            return false
        }
        return true
    }
    
    public final class View: UIView, ComponentTaggedView {
        public final class Tag {
        }
        
        public func matches(tag: Any) -> Bool {
            if let _ = tag as? Tag, self.isCentral {
                return true
            }
            return false
        }
        
        private var isCentral = false
        private var component: PhoneDemoComponent?
        
        private let decorationContainerView: UIView
        private var decorationView: PhoneDemoDecorationView?
        private let containerView: UIView
        private let phoneView: PhoneView
            
        private var playbackStatusDisposable: Disposable?
        
        public var ready: Signal<Bool, NoError> {
            if let videoNode = self.phoneView.videoNode {
                return videoNode.ready
                |> map { _ in
                    return true
                }
            } else {
                return .single(true)
            }
        }
        
        public override init(frame: CGRect) {
            self.decorationContainerView = UIView(frame: frame)
            self.decorationContainerView.clipsToBounds = true
            
            self.containerView = UIView(frame: frame)
            self.containerView.clipsToBounds = true
            
            self.phoneView = PhoneView(frame: CGRect(origin: .zero, size: phoneSize))
            self.phoneView.isUserInteractionEnabled = false
            
            super.init(frame: frame)
            // The feature's demo video in a phone frame: an illustration; the page's title and text describe it.
            self.accessibilityElementsHidden = true
            
            self.addSubview(self.decorationContainerView)
            self.addSubview(self.containerView)
            self.containerView.addSubview(self.phoneView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.playbackStatusDisposable?.dispose()
        }
        
        public func update(component: PhoneDemoComponent, availableSize: CGSize, environment: Environment<DemoPageEnvironment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            self.containerView.frame = CGRect(origin: .zero, size: availableSize)
            self.decorationContainerView.frame = CGRect(origin: CGPoint(x: -availableSize.width * 0.5, y: 0.0), size: CGSize(width: availableSize.width * 2.0, height: availableSize.height))
            let phoneGeometry = component.model.phoneGeometry
            self.phoneView.bounds = CGRect(origin: .zero, size: phoneGeometry.size)
            self.phoneView.model = component.model
            
            switch component.decoration {
                case .none:
                    break
                case .dataRain:
                    if #available(iOS 10.0, *) {
                        if let _ = self.decorationView as? MatrixView {
                        } else if let decorationView = MatrixView(test: true) {
                            decorationView.frame = self.decorationContainerView.bounds.insetBy(dx: availableSize.width * 0.5, dy: 0.0)
                            self.decorationView = decorationView
                            self.decorationContainerView.addSubview(decorationView)
                        }
                    }
                case .swirlStars:
                    if let _ = self.decorationView as? SwirlStarsView {
                    } else {
                        let decorationView = SwirlStarsView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .fasterStars:
                    if let _ = self.decorationView as? FasterStarsView {
                    } else {
                        let decorationView = FasterStarsView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                        
                        self.playbackStatusDisposable = (self.phoneView.playbackStatus
                        |> deliverOnMainQueue).start(next: { [weak decorationView] status in
                            if let starsView = decorationView, let status = status {
                                if status.timestamp > 8.0 {
                                    starsView.resetAnimation()
                                } else if status.timestamp > 0.85 {
                                    starsView.startAnimation()
                                }
                            }
                        })
                    }
                case .badgeStars:
                    if let _ = self.decorationView as? BadgeStarsView {
                    } else {
                        let decorationView = BadgeStarsView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .emoji:
                    if let _ = self.decorationView as? EmojiStarsView {
                    } else {
                        let decorationView = EmojiStarsView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .hello:
                    if let _ = self.decorationView as? HelloView {
                    } else {
                        let decorationView = HelloView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .tag:
                    if let _ = self.decorationView as? TagStarsView {
                    } else {
                        let decorationView = TagStarsView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .business:
                    if let _ = self.decorationView as? BadgeBusinessView {
                    } else {
                        let decorationView = BadgeBusinessView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
                case .todo:
                    if let _ = self.decorationView as? TodoChecksView {
                    } else {
                        let decorationView = TodoChecksView(frame: self.decorationContainerView.bounds)
                        self.decorationView = decorationView
                        self.decorationContainerView.addSubview(decorationView)
                    }
            }
        
            self.phoneView.setup(context: component.context, videoFile: component.videoFile, position: component.position, videoRendering: component.videoRendering)
        
            var mappedPosition = environment[DemoPageEnvironment.self].position
            mappedPosition *= abs(mappedPosition)
            
            let scale: CGFloat = availableSize.width / 390.0
            self.phoneView.displayScale = scale
            
            let phoneX = mappedPosition * 50.0 * scale
            let phoneY: CGFloat
            switch component.position {
                case .top:
                    // The video box's lower edge on the page's lower edge (for the drawn frames this is the old
                    // `-height / 2 + 24 + 149`, since 12 + 354 = 539 - 173).
                    phoneY = availableSize.height + (phoneGeometry.size.height / 2.0 - (phoneGeometry.screenFrame.minY + phoneVideoHeight) + abs(mappedPosition) * 24.0) * scale
                case .bottom:
                    // The video box's upper edge on the page's upper edge.
                    phoneY = (phoneGeometry.size.height / 2.0 - (phoneGeometry.screenFrame.maxY - phoneVideoHeight) - abs(mappedPosition) * 24.0) * scale
            }
            
            let isVisible = environment[DemoPageEnvironment.self].isDisplaying
            let isCentral = environment[DemoPageEnvironment.self].isCentral
            self.isCentral = isCentral
            
            if let decorationView = self.decorationView {
                decorationView.setVisible(isVisible && abs(mappedPosition) < 0.4)
            }
            
            self.phoneView.center = CGPoint(x: availableSize.width / 2.0 + phoneX, y: phoneY)
            self.phoneView.screenRotation = mappedPosition * -0.7
            
            var perspective = CATransform3DMakeScale(scale, scale, 1.0)
            perspective.m34 = mappedPosition / 50.0
            self.phoneView.layer.transform = CATransform3DRotate(perspective, 0.1, 0, 1, 0)
            
            if abs(mappedPosition) < .ulpOfOne {
                self.phoneView.play()
            } else if !isVisible {
                self.phoneView.reset()
                self.decorationView?.resetAnimation()
            }
            
            if let _ = transition.userData(DemoAnimateInTransition.self), abs(mappedPosition) < .ulpOfOne {
                let from: CGFloat
                switch component.position {
                    case .top:
                        from = -200.0
                    case .bottom:
                        from = 200.0
                }
                self.containerView.layer.animateBoundsOriginYAdditive(from: from, to: 0.0, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
            }
            
            return availableSize
        }
    }
    
    public func makeView() -> View {
        return View()
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<DemoPageEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment, transition: transition)
    }
}

private final class VideoDecoration: UniversalVideoDecoration {
    public let backgroundNode: ASDisplayNode? = nil
    public let contentContainerNode: ASDisplayNode
    public let foregroundNode: ASDisplayNode? = nil
    
    private var contentNode: (ASDisplayNode & UniversalVideoContentNode)?
    
    private var validLayout: (size: CGSize, actualSize: CGSize)?
    
    public init() {
        self.contentContainerNode = ASDisplayNode()
    }
    
    public func updateContentNode(_ contentNode: (UniversalVideoContentNode & ASDisplayNode)?) {
        if self.contentNode !== contentNode {
            let previous = self.contentNode
            self.contentNode = contentNode
            
            if let previous = previous {
                if previous.supernode === self.contentContainerNode {
                    previous.removeFromSupernode()
                }
            }
            
            if let contentNode = contentNode {
                if contentNode.supernode !== self.contentContainerNode {
                    self.contentContainerNode.addSubnode(contentNode)
                    if let validLayout = self.validLayout {
                        contentNode.frame = CGRect(origin: CGPoint(), size: validLayout.size)
                        contentNode.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                    }
                }
            }
        }
    }
    
    public func updateCorners(_ corners: ImageCorners) {
        self.contentContainerNode.clipsToBounds = true
        if isRoundEqualCorners(corners) {
            self.contentContainerNode.cornerRadius = corners.topLeft.radius
        } else {
            let boundingSize: CGSize = CGSize(width: max(corners.topLeft.radius, corners.bottomLeft.radius) + max(corners.topRight.radius, corners.bottomRight.radius), height: max(corners.topLeft.radius, corners.topRight.radius) + max(corners.bottomLeft.radius, corners.bottomRight.radius))
            let size: CGSize = CGSize(width: boundingSize.width + corners.extendedEdges.left + corners.extendedEdges.right, height: boundingSize.height + corners.extendedEdges.top + corners.extendedEdges.bottom)
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: boundingSize, intrinsicInsets: UIEdgeInsets())
            guard let context = DrawingContext(size: size, clear: true) else {
                return
            }
            context.withContext { ctx in
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.fill(arguments.drawingRect)
            }
            addCorners(context, arguments: arguments)
            
            if let maskImage = context.generateImage() {
                let mask = CALayer()
                mask.contents = maskImage.cgImage
                mask.contentsScale = maskImage.scale
                mask.contentsCenter = CGRect(x: max(corners.topLeft.radius, corners.bottomLeft.radius) / maskImage.size.width, y: max(corners.topLeft.radius, corners.topRight.radius) / maskImage.size.height, width: (maskImage.size.width - max(corners.topLeft.radius, corners.bottomLeft.radius) - max(corners.topRight.radius, corners.bottomRight.radius)) / maskImage.size.width, height: (maskImage.size.height - max(corners.topLeft.radius, corners.topRight.radius) - max(corners.bottomLeft.radius, corners.bottomRight.radius)) / maskImage.size.height)
                
                self.contentContainerNode.layer.mask = mask
                self.contentContainerNode.layer.mask?.frame = self.contentContainerNode.bounds
            }
        }
    }
    
    public func updateClippingFrame(_ frame: CGRect, completion: (() -> Void)?) {
        self.contentContainerNode.layer.animate(from: NSValue(cgRect: self.contentContainerNode.bounds), to: NSValue(cgRect: frame), keyPath: "bounds", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.25, removeOnCompletion: false, completion: { _ in
        })

        if let maskLayer = self.contentContainerNode.layer.mask {
            maskLayer.animate(from: NSValue(cgRect: self.contentContainerNode.bounds), to: NSValue(cgRect: frame), keyPath: "bounds", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.25, removeOnCompletion: false, completion: { _ in
            })
            
            maskLayer.animate(from: NSValue(cgPoint: maskLayer.position), to: NSValue(cgPoint: CGPoint(x: frame.midX, y: frame.midY)), keyPath: "position", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.25, removeOnCompletion: false, completion: { _ in
            })
        }
        
        if let contentNode = self.contentNode {
            contentNode.layer.animate(from: NSValue(cgPoint: contentNode.layer.position), to: NSValue(cgPoint: CGPoint(x: frame.midX, y: frame.midY)), keyPath: "position", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.25, removeOnCompletion: false, completion: { _ in
                completion?()
            })
        }
    }
    
    public func updateContentNodeSnapshot(_ snapshot: UIView?) {
    }
    
    public func updateLayout(size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.validLayout = (size, actualSize)
        
        let bounds = CGRect(origin: CGPoint(), size: size)
        if let backgroundNode = self.backgroundNode {
            transition.updateFrame(node: backgroundNode, frame: bounds)
        }
        if let foregroundNode = self.foregroundNode {
            transition.updateFrame(node: foregroundNode, frame: bounds)
        }
        transition.updateFrame(node: self.contentContainerNode, frame: bounds)
        if let maskLayer = self.contentContainerNode.layer.mask {
            transition.updateFrame(layer: maskLayer, frame: bounds)
        }
        if let contentNode = self.contentNode {
            transition.updateFrame(node: contentNode, frame: CGRect(origin: CGPoint(), size: size))
            contentNode.updateLayout(size: size, actualSize: actualSize, transition: transition)
        }
    }
    
    public func setStatus(_ status: Signal<MediaPlayerStatus?, NoError>) {
    }
    
    public func tap() {
    }
}

/// Plays a looping, muted video for `PhoneDemoComponent.VideoRendering.decodedAtDisplaySize`. AVAssetReader decodes it
/// with VideoToolbox straight to the size the phone shows it (the file's aspect kept), and an
/// AVSampleBufferDisplayLayer presents the frames on its own timebase at the file's frame rate. Only the small frames
/// are queued: the app's player would queue a dozen full-size ones (5.6 MB each for a 1284x2778 screen recording)
/// and keep FFmpeg's per-picture tables for the full size besides.
private final class PhoneDemoScaledVideoView: UIView {
    override static var layerClass: AnyClass {
        return AVSampleBufferDisplayLayer.self
    }
    
    private var displayLayer: AVSampleBufferDisplayLayer {
        return self.layer as! AVSampleBufferDisplayLayer
    }
    
    private let context: AccountContext
    private let file: TelegramMediaFile
    private let fetchDisposable = MetaDisposable()
    private let dataDisposable = MetaDisposable()
    private let localPath: String
    private var isLoading = false
    private var pixelSize: CGSize?
    private var wantsPlayback = false
    private var session: PhoneDemoScaledVideoSession?
    
    private(set) var isReady = false
    var readyUpdated: (() -> Void)?
    
    init(context: AccountContext, file: TelegramMediaFile) {
        self.context = context
        self.file = file
        // A plain copy: the media cache may keep the file encrypted, and AVFoundation reads only a plain file. It
        // outlives the view, so the demo plays at once the next time; Storage Usage clears it with "Misc".
        self.localPath = PatchgramDemoVideoCache.videoPath(accountBasePath: context.account.basePath, fileId: file.fileId.id)
        
        super.init(frame: CGRect())
        
        self.isUserInteractionEnabled = false
        self.displayLayer.videoGravity = .resize
        
        if !self.hasLocalFile {
            self.load()
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.fetchDisposable.dispose()
        self.dataDisposable.dispose()
        self.session?.invalidate()
    }
    
    /// Read from the disk every time: the copy can be cleared while the view lives.
    private var hasLocalFile: Bool {
        return FileManager.default.fileExists(atPath: self.localPath)
    }
    
    private func load() {
        guard !self.isLoading else {
            return
        }
        self.isLoading = true
        
        let context = self.context
        let file = self.file
        let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
        self.fetchDisposable.set(context.engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .video).startStrict())
        
        let localPath = self.localPath
        let accountBasePath = context.account.basePath
        self.dataDisposable.set((context.engine.resources.data(resource: EngineMediaResource(file.resource))
        |> filter { $0.isComplete }
        |> take(1)
        |> mapToSignal { data -> Signal<Bool, NoError> in
            // Exported inside its own signal, so the result is delivered before the completion. Delivering
            // `take(1)`'s value and completion onto a concurrent queue let the completion overtake the value while
            // the export ran, and the value was dropped.
            return Signal { subscriber in
                Queue.concurrentDefaultQueue().async {
                    // Written beside `localPath` and renamed, so two views of one video may export it at once.
                    PatchgramDemoVideoCache.prepareDirectory(accountBasePath: accountBasePath)
                    subscriber.putNext(data.export(to: localPath))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] exported in
            guard let self else {
                return
            }
            self.isLoading = false
            // After a failed export the next `play()` tries again.
            if exported {
                self.startIfPossible()
            }
        }))
    }
    
    /// The frame's size in screen pixels. The first one decides the decoding size.
    func updateDisplayPixelSize(_ size: CGSize) {
        guard size.width >= 2.0, size.height >= 2.0, self.pixelSize == nil else {
            return
        }
        self.pixelSize = size
        self.startIfPossible()
    }
    
    func play() {
        self.wantsPlayback = true
        self.startIfPossible()
    }
    
    /// Stops and forgets the position: the next `play()` starts from the beginning, as the standard player's
    /// pause-and-seek-to-zero does.
    func stop() {
        self.wantsPlayback = false
        self.session?.invalidate()
        self.session = nil
        self.displayLayer.flush()
    }
    
    private func startIfPossible() {
        guard self.wantsPlayback, self.session == nil, let pixelSize = self.pixelSize else {
            return
        }
        guard self.hasLocalFile else {
            self.load()
            return
        }
        let session = PhoneDemoScaledVideoSession(path: self.localPath, displayPixelSize: pixelSize, layer: self.displayLayer)
        session.firstFrameEnqueued = { [weak self] in
            guard let self, !self.isReady else {
                return
            }
            self.isReady = true
            self.readyUpdated?()
        }
        self.session = session
        session.start()
    }
}

private final class PhoneDemoScaledVideoSession {
    private let queue = DispatchQueue(label: "PhoneDemoScaledVideoSession", qos: .userInitiated)
    private let layer: AVSampleBufferDisplayLayer
    private let asset: AVURLAsset
    private let displayPixelSize: CGSize
    private let timebase: CMTimebase?
    
    // Confined to `queue`.
    private var track: AVAssetTrack?
    private var outputSettings: [String: Any] = [:]
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var frameDuration = CMTime(value: 1, timescale: 60)
    private var trackEndTime: CMTime = .positiveInfinity
    private var firstPresentationTime: CMTime?
    private var lastEndTime: CMTime = .zero
    private var loopOffset: CMTime = .zero
    private var didStartTimebase = false
    private var isInvalidated = false
    
    /// Called on the main queue.
    var firstFrameEnqueued: (() -> Void)?
    
    init(path: String, displayPixelSize: CGSize, layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
        self.asset = AVURLAsset(url: URL(fileURLWithPath: path))
        self.displayPixelSize = displayPixelSize
        
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        self.timebase = timebase
        if let timebase {
            CMTimebaseSetRate(timebase, rate: 0.0)
            layer.controlTimebase = timebase
        }
    }
    
    func start() {
        self.queue.async { [weak self] in
            guard let self, !self.isInvalidated else {
                return
            }
            guard let track = self.asset.tracks(withMediaType: .video).first else {
                return
            }
            self.track = track
            if track.timeRange.isValid && track.timeRange.duration.isNumeric {
                self.trackEndTime = track.timeRange.end
            }
            if track.minFrameDuration.isValid && track.minFrameDuration.seconds > 0.0 {
                self.frameDuration = track.minFrameDuration
            }
            
            // Kept to the file's aspect (the layer stretches it to the frame as the standard player does), never
            // larger than the file, rounded to even sizes for 4:2:0.
            let naturalSize = track.naturalSize
            guard naturalSize.width > 0.0, naturalSize.height > 0.0 else {
                return
            }
            let scale = min(1.0, max(self.displayPixelSize.width / naturalSize.width, self.displayPixelSize.height / naturalSize.height))
            let width = max(2, Int(ceil(naturalSize.width * scale / 2.0)) * 2)
            let height = max(2, Int(ceil(naturalSize.height * scale / 2.0)) * 2)
            self.outputSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            guard self.makeReader() else {
                return
            }
            self.layer.requestMediaDataWhenReady(on: self.queue, using: { [weak self] in
                self?.fill()
            })
        }
    }
    
    /// Callers drop the session right after this, so it must not depend on the session outliving the call. The request
    /// is stopped here, before returning: a request left running calls its block again as soon as it returns while the
    /// layer can take more frames, and with the session gone the block (which holds it weakly) enqueues nothing, so
    /// the layer keeps calling it and a thread spins at 100% for as long as the layer lives, one per stopped session
    /// (measured: four after paging through Premium "What's Included", and the phone heated up). Stopping it here also
    /// keeps a late stop from cancelling the request of the session that replaces this one on the same layer. The
    /// reader is cancelled on the queue, which holds the session strongly until then.
    func invalidate() {
        self.layer.stopRequestingMediaData()
        self.queue.async { [self] in
            self.isInvalidated = true
            self.reader?.cancelReading()
            self.reader = nil
            self.output = nil
        }
        if let timebase = self.timebase {
            CMTimebaseSetRate(timebase, rate: 0.0)
        }
    }
    
    private func makeReader() -> Bool {
        guard let track = self.track, let reader = try? AVAssetReader(asset: self.asset) else {
            return false
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: self.outputSettings)
        output.alwaysCopiesSampleData = false
        // Looping rewinds the same reader instead of building a new decoder every pass.
        output.supportsRandomAccess = true
        guard reader.canAdd(output) else {
            return false
        }
        reader.add(output)
        guard reader.startReading() else {
            return false
        }
        self.reader = reader
        self.output = output
        return true
    }
    
    private func fill() {
        while !self.isInvalidated && self.layer.isReadyForMoreMediaData {
            guard let sampleBuffer = self.nextSampleBuffer() else {
                self.layer.stopRequestingMediaData()
                return
            }
            self.layer.enqueue(sampleBuffer)
            if !self.didStartTimebase, let timebase = self.timebase {
                self.didStartTimebase = true
                CMTimebaseSetTime(timebase, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                CMTimebaseSetRate(timebase, rate: 1.0)
                DispatchQueue.main.async { [weak self] in
                    self?.firstFrameEnqueued?()
                }
            }
        }
    }
    
    private func nextSampleBuffer() -> CMSampleBuffer? {
        for _ in 0 ..< 2 {
            guard let reader = self.reader, let output = self.output else {
                return nil
            }
            while let sampleBuffer = output.copyNextSampleBuffer() {
                let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                // A file whose edit list runs past its last frame (ffmpeg's B-frame edit lists round the duration up,
                // e.g. 18.134 s over frames ending at 18.1333 s) gets one more frame from a fresh reader, black, at
                // the very end of the track's time range. It is outside the track, and shown it flashed black on
                // the first loop (a rewound reader does not produce it). Measured on all four usage example videos.
                if CMTimeCompare(presentationTime, self.trackEndTime) >= 0 {
                    continue
                }
                var duration = CMSampleBufferGetDuration(sampleBuffer)
                if !duration.isValid || duration.seconds <= 0.0 {
                    duration = self.frameDuration
                }
                if self.firstPresentationTime == nil {
                    self.firstPresentationTime = presentationTime
                }
                let endTime = CMTimeAdd(presentationTime, duration)
                if CMTimeCompare(endTime, self.lastEndTime) > 0 {
                    self.lastEndTime = endTime
                }
                if self.loopOffset == .zero {
                    return sampleBuffer
                }
                var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: CMTimeAdd(presentationTime, self.loopOffset), decodeTimeStamp: .invalid)
                var retimedSampleBuffer: CMSampleBuffer?
                CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &retimedSampleBuffer)
                return retimedSampleBuffer
            }
            
            // The end of the file: start the next pass right after the last frame.
            guard let firstPresentationTime = self.firstPresentationTime, let track = self.track else {
                return nil
            }
            self.loopOffset = CMTimeAdd(self.loopOffset, CMTimeSubtract(self.lastEndTime, firstPresentationTime))
            self.lastEndTime = .zero
            switch reader.status {
            case .reading:
                output.reset(forReadingTimeRanges: [NSValue(timeRange: track.timeRange)])
            case .completed:
                guard self.makeReader() else {
                    return nil
                }
            default:
                return nil
            }
        }
        return nil
    }
}
