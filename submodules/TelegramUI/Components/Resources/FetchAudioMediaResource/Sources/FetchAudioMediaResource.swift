import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import FFMpegBinding
import LocalMediaResources

public func fetchLocalFileAudioMediaResource(resource: LocalFileAudioMediaResource) -> Signal<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError> {
    let tempFile = EngineTempBox.shared.tempFile(fileName: "audio.ogg")
    guard FFMpegOpusTrimmer.trim(resource.path, to: tempFile.path, start: resource.trimRange?.lowerBound ?? 0.0, end: resource.trimRange?.upperBound ?? 1.0) else {
        EngineTempBox.shared.dispose(tempFile)
        return .fail(.generic)
    }
    // Sending a trimmed draft remuxes it after recording has finished. Preserve that recording's
    // vendor (including an empty one), rather than letting FFmpeg replace it with Lavf.
    if let vendor = PatchgramVoiceOrigin.readVendor(path: resource.path) {
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: tempFile.path))
            let updated = PatchgramVoiceOrigin.replacingVendor(in: data, with: vendor)
            try updated.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic)
        } catch {
            EngineTempBox.shared.dispose(tempFile)
            return .fail(.generic)
        }
    }

    return .single(.moveTempFile(file: tempFile))
}
