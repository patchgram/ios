import Foundation
import AVFoundation
import UIKit
import MozjpegBinding
import PatchgramMediaOrigin

public func scaleImageToPixelSize(image: UIImage, size: CGSize) -> UIImage? {
    UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
    image.draw(in: CGRect(origin: CGPoint(), size: size), blendMode: .copy, alpha: 1.0)
    let result = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    
    return result
}

public func extractImageExtraScans(_ data: Data) -> [Int] {
    return extractJPEGDataScans(data).map { item in
        return item.intValue
    }
}

/// Encodes at the quality it is given, with optional 4:4:4 chroma, and — like every JPEG this app
/// sends — progressively.
///
/// `compressImageToJPEG` below cannot do this: it hands off to the mozjpeg encoder first, and only
/// falls back to the ImageIO path that reads `quality` if that fails, which it does not. Its fixed
/// 72 / 4:2:0 is right for photographs and wrong for screenshots of text. Progressive output is not
/// optional — a sent photo is read back through the byte offsets in the server's progressive scan
/// table, and for the sender those offsets index into this file.
public func compressImageToProgressiveJPEG(_ image: UIImage, quality: Int, disableChromaSubsampling: Bool, tempFilePath: String) -> Data? {
    return compressProgressiveJPEGData(image, tempFilePath, Int32(quality), disableChromaSubsampling)
}

public func compressImageToJPEG(_ image: UIImage, quality: Float, tempFilePath: String) -> Data? {
    if let result = compressJPEGData(image, tempFilePath) {
        return result
    }
    
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else {
        return nil
    }
    
    let options = NSMutableDictionary()
    options.setObject(quality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
    
    guard let cgImage = image.cgImage else {
        return nil
    }
    CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
    CGImageDestinationFinalize(destination)
    
    if data.length == 0 {
        return nil
    }
    
    return data as Data
}

public func compressImageToJPEGXL(_ image: UIImage, quality: Int) -> Data? {
    return compressJPEGXLData(image, Int32(quality))
}

public func decompressImageFromJPEGXL(data: Data) -> UIImage? {
    return decompressJPEGXLData(data)
}

@available(iOSApplicationExtension 11.0, iOS 11.0, *)
public func compressImage(_ image: UIImage, quality: Float) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, AVFileType.heic as CFString, 1, nil) else {
        return nil
    }
    
    let options = NSMutableDictionary()
    options.setObject(quality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
    
    guard let cgImage = image.cgImage else {
        return nil
    }
    CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
    CGImageDestinationFinalize(destination)
    
    if data.length == 0 {
        return nil
    }
    
    return data as Data
}

public enum MiniThumbnailType {
    case image
    case avatar
}

public func compressImageMiniThumbnail(_ image: UIImage, type: MiniThumbnailType = .image) -> Data? {
    switch type {
    case .image:
        return compressMiniThumbnail(image, CGSize(width: 40.0, height: 40.0))
    case .avatar:
        var size: CGFloat = 8.0
        var data = compressMiniThumbnail(image, CGSize(width: size, height: size))
        while true {
            size += 1.0
            if let candidateData = compressMiniThumbnail(image, CGSize(width: size, height: size)) {
                if candidateData.count >= 32 {
                    break
                } else {
                    data = candidateData
                }
            } else {
                break
            }
        }

        return data
    }
}

/// Patchgram "Media origin": tell the JPEG encoder what outgoing headers should claim.
///
/// This lives here rather than in the settings layer because `MozjpegBinding` is a leaf that
/// consumers do not import directly — `ImageCompression` is already the seam between Swift and that
/// encoder, so it is the one place that can hold both halves without anyone gaining a dependency
/// they had no other reason for.
///
/// `targetId` empty, or naming a target that is not available, leaves the encoder at its defaults.
/// Unknown randomizes the JFIF density for each encoded JPEG without adding identifying metadata.
public func patchgramApplyMediaOrigin(targetId: String) {
    if targetId == PatchgramMediaOriginUnknownTargetId || targetId == "custom" {
        patchgramSetJPEGOrigin(0, 0, 0, nil, true)
        return
    }
    guard let target = PatchgramMediaOrigin.target(id: targetId) else {
        patchgramSetJPEGOrigin(0, 0, 0, nil, false)
        return
    }
    let iccData = target.iccSegmentBody.map({ Data($0) })
    patchgramSetJPEGOrigin(target.densityUnit, target.xDensity, target.yDensity, iccData, false)
}

public let PatchgramMediaOriginUnknownTargetId = "unknown"
