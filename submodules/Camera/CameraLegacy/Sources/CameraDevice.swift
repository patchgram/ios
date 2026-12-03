import Foundation
import AVFoundation
import SwiftSignalKit
import Camera
import TelegramCore

private let defaultFPS: Double = 30.0

final class CameraDevice {
    var position: Camera.Position = .back
    private var hasMultiCam = false
    var queue: Queue?
    
    deinit {
        if let videoDevice = self.videoDevice {
            self.unsubscribeFromChanges(videoDevice)
        }
    }
    
    private(set) var videoDevice: AVCaptureDevice? = nil {
        didSet {
            if let previousVideoDevice = oldValue {
                self.transaction(previousVideoDevice) { $0.cancelVideoZoomRamp() }
                self.unsubscribeFromChanges(previousVideoDevice)
            }
            self.videoDevicePromise.set(.single(self.videoDevice))
            if let videoDevice = self.videoDevice {
                self.subscribeForChanges(videoDevice)
            }
        }
    }
    private var videoDevicePromise = Promise<AVCaptureDevice?>()
    
    private(set) var audioDevice: AVCaptureDevice? = nil
        
    /// Which piece of hardware a position maps to. Also used to answer what a camera can zoom to
    /// before a session has been built, so the UI does not have to wait for the capture stack.
    ///
    /// `frontPreference` is the iPhone Duo's choice between its two user-facing cameras (iOS 27.1+). It is
    /// `.automatic` on every other device, and it is not applied to a multi-camera session, whose inputs must
    /// support running together.
    static func selectDevice(position: Camera.Position, dual: Bool, frontPreference: Camera.FrontCameraPreference = .automatic) -> AVCaptureDevice? {
        if position == .front, !dual, frontPreference != .automatic, let device = cameraFrontDevice(for: frontPreference) {
            return device
        }
        var selectedDevice: AVCaptureDevice?
        if #available(iOS 13.0, *), position != .front && !dual {
            if let device = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: position) {
                selectedDevice = device
            } else if let device = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: position) {
                selectedDevice = device
            } else if let device = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: position) {
                selectedDevice = device
            } else if let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInTelephotoCamera], mediaType: .video, position: position).devices.first {
                selectedDevice = device
            }
        } else {
            if selectedDevice == nil {
                selectedDevice = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInTelephotoCamera], mediaType: .video, position: position).devices.first
            }
        }
        return selectedDevice
    }

    func configure(for session: CameraSession, position: Camera.Position, dual: Bool, switchAudio: Bool, frontPreference: Camera.FrontCameraPreference = .automatic) {
        self.position = position
        self.hasMultiCam = session.hasMultiCam

        let selectedDevice = CameraDevice.selectDevice(position: position, dual: dual, frontPreference: frontPreference)
        if frontPreference != .automatic {
            Logger.shared.log("Camera", "Duo: front preference \(frontPreference), position=\(position.rawValue), dual=\(dual), selected \(cameraDeviceDescription(selectedDevice)); available: \(cameraVideoDevicesDescription())")
        }

        if selectedDevice == nil, #available(iOS 13.0, *) {
            let allDevices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInDualCamera, .builtInTripleCamera, .builtInTelephotoCamera, .builtInDualWideCamera, .builtInTrueDepthCamera, .builtInWideAngleCamera, .builtInUltraWideCamera], mediaType: .video, position: position).devices
            Logger.shared.log("Camera", "No device selected, availabled devices: \(allDevices)")
        }
        
        self.videoDevice = selectedDevice
        self.videoDevicePromise.set(.single(selectedDevice))
        
        if switchAudio {
            self.audioDevice = AVCaptureDevice.default(for: .audio)
        }
    }
    
    private(set) var photoDimensions: CMVideoDimensions?
    
    /// `requiredAspectRatio` is for round videos: the round crop is taken out of the short side of
    /// the frame, so picking a 16:9 format over the 4:3 one the recorder has always used would show
    /// a narrower slice of the scene — a silent zoom rather than a sharper picture. Ask for the
    /// shape first. Stabilized formats at the requested rate take priority for round videos;
    /// an alternate shape is used only if none of those formats provides the preferred shape.
    /// Without it, the format follows `captureMode` (`cameraFormatRule`).
    func configureDeviceFormat(maxDimensions: CMVideoDimensions, maxFramerate: Double, requiredAspectRatio: Double? = nil, captureMode: CameraCaptureMode? = nil) {
        guard let device = self.videoDevice else {
            return
        }
        self.photoDimensions = nil
        self.transaction(device) { device in
            if let requiredAspectRatio {
                self.configureRoundVideoDeviceFormat(device: device, maxDimensions: maxDimensions, maxFramerate: maxFramerate, requiredAspectRatio: requiredAspectRatio)
            } else {
                var formats: [AVCaptureDevice.Format] = []
                var descriptors: [CameraFormatDescriptor] = []
                for format in device.formats {
                    if format.mediaType != .video || format.value(forKey: "isPhotoFormat") as? Bool == true {
                        continue
                    }
                    descriptors.append(cameraFormatDescriptor(format, index: formats.count))
                    formats.append(format)
                }
                
                let rule = cameraFormatRule(captureMode: captureMode, legacyMaxDimensions: CameraFormatDescriptor.Dimensions(width: maxDimensions.width, height: maxDimensions.height))
                if let bestDescriptor = cameraPreferredFormat(formats: descriptors, rule: rule, maxFramerate: maxFramerate) {
                    let bestFormat = formats[bestDescriptor.index]
                    device.activeFormat = bestFormat
                    
                    if case .photo = rule, let photoDimensions = cameraPreferredPhotoDimensions(for: bestDescriptor) {
                        self.photoDimensions = CMVideoDimensions(width: photoDimensions.width, height: photoDimensions.height)
                    }
                    
                    Logger.shared.log("Camera", "Selected format:")
                    Logger.shared.log("Camera", bestFormat.description)
                } else {
                    Logger.shared.log("Camera", "No format selected")
                }
            }
            
            #if DEBUG
            Logger.shared.log("Camera", "Available formats:")
            for format in device.formats {
                Logger.shared.log("Camera", format.description)
            }
            #endif
            
            if let targetFPS = device.actualFPS(maxFramerate) {
                device.activeVideoMinFrameDuration = targetFPS.duration
                device.activeVideoMaxFrameDuration = targetFPS.duration
            }
            
            if device.isLowLightBoostSupported {
                device.automaticallyEnablesLowLightBoostWhenAvailable = true
            }
                        
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
        }
    }
    
    /// Patchgram: the round-video format choice (aspect ratio first, then a stabilized format at the
    /// requested rate). Runs inside `configureDeviceFormat`'s configuration transaction.
    private func configureRoundVideoDeviceFormat(device: AVCaptureDevice, maxDimensions: CMVideoDimensions, maxFramerate: Double, requiredAspectRatio: Double) {
        func collectCandidates(requiringAspectRatio aspectRatio: Double?, requiringFramerate: Bool = false) -> (candidates: [AVCaptureDevice.Format], photoCandidates: [AVCaptureDevice.Format]) {
            var maxWidth: Int32 = 0
            var maxHeight: Int32 = 0
            var hasSecondaryZoomLevels = false
            var candidates: [AVCaptureDevice.Format] = []
            var photoCandidates: [AVCaptureDevice.Format] = []
     outer: for format in device.formats {
                if format.mediaType != .video || format.value(forKey: "isPhotoFormat") as? Bool == true {
                    continue
                }
                if #available(iOS 13.0, *), self.hasMultiCam, !format.isMultiCamSupported {
                    continue
                }
                if requiringFramerate && !format.videoSupportedFrameRateRanges.contains(where: { $0.contains(rate: maxFramerate) }) {
                    continue
                }
                let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
                if requiringFramerate && subtype != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
                    continue
                }
                
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                if let aspectRatio, dimensions.height > 0, abs(Double(dimensions.width) / Double(dimensions.height) - aspectRatio) > 0.01 {
                    continue
                }
                if dimensions.width >= maxWidth && dimensions.width <= maxDimensions.width && dimensions.height >= maxHeight && dimensions.height <= maxDimensions.height {
                    if dimensions.width > maxWidth {
                        hasSecondaryZoomLevels = false
                        candidates.removeAll()
                        if requiringFramerate {
                            photoCandidates.removeAll()
                        }
                    }
                    if subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
                        for range in format.videoSupportedFrameRateRanges {
                            if !requiringFramerate && range.maxFrameRate > 60 {
                                continue outer
                            }
                        }
                        
                        maxWidth = dimensions.width
                        maxHeight = dimensions.height
                        
                        if #available(iOS 16.0, *), !format.secondaryNativeResolutionZoomFactors.isEmpty {
                            hasSecondaryZoomLevels = true
                            candidates.append(format)
                            if format.isHighPhotoQualitySupported {
                                photoCandidates.append(format)
                            }
                        } else if !hasSecondaryZoomLevels {
                            candidates.append(format)
                            if #available(iOS 15.0, *), format.isHighPhotoQualitySupported {
                                photoCandidates.append(format)
                            }
                        }
                    }
                }
            }
            return (candidates, photoCandidates)
        }
        
        // Round videos need a format that can deliver the requested rate before resolution
        // or photo quality breaks ties. A 30 fps photo format must not displace a 60 fps video
        // format, and a range extending past 60 is valid if it includes the requested rate.
        var (candidates, photoCandidates) = collectCandidates(requiringAspectRatio: requiredAspectRatio, requiringFramerate: true)
        if candidates.isEmpty {
            // Keep the round video's framing when this shape only supports a lower rate.
            (candidates, photoCandidates) = collectCandidates(requiringAspectRatio: requiredAspectRatio)
            if candidates.isEmpty {
                (candidates, photoCandidates) = collectCandidates(requiringAspectRatio: nil, requiringFramerate: true)
                if candidates.isEmpty {
                    (candidates, photoCandidates) = collectCandidates(requiringAspectRatio: nil)
                }
            }
        }
        
        var stabilizedFormat: AVCaptureDevice.Format?
        let formats = device.formats
        let stabilizationFormats = formats.enumerated().compactMap { index, format -> RoundVideoStabilizationFormat? in
            guard format.mediaType == .video,
                  format.value(forKey: "isPhotoFormat") as? Bool != true,
                  CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else {
                return nil
            }
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let supportsMultiCam: Bool
            if #available(iOS 13.0, *) {
                supportsMultiCam = format.isMultiCamSupported
            } else {
                supportsMultiCam = false
            }
            return RoundVideoStabilizationFormat(index: index, width: dimensions.width, height: dimensions.height, frameRateRanges: format.videoSupportedFrameRateRanges.map { $0.minFrameRate ... $0.maxFrameRate }, supportsStandardStabilization: format.isVideoStabilizationModeSupported(.standard), supportsMultiCam: supportsMultiCam)
        }
        if let index = roundVideoStabilizedFormatIndex(formats: stabilizationFormats, preferredWidth: maxDimensions.width, preferredHeight: maxDimensions.height, targetFrameRate: maxFramerate, preferredAspectRatio: requiredAspectRatio, requiresMultiCam: self.hasMultiCam) {
            stabilizedFormat = formats[index]
        }

        if !candidates.isEmpty || stabilizedFormat != nil {
            var bestFormat: AVCaptureDevice.Format?
photoOuter: for format in photoCandidates {
                for range in format.videoSupportedFrameRateRanges {
                    if range.maxFrameRate > maxFramerate {
                        continue photoOuter
                    }
                    bestFormat = format
                }
            }
            if bestFormat == nil {
         outer: for format in candidates {
                    for range in format.videoSupportedFrameRateRanges {
                        if range.maxFrameRate > maxFramerate {
                            continue outer
                        }
                        bestFormat = format
                    }
                }
            }
            if bestFormat == nil {
                bestFormat = candidates.last
            }
            if let stabilizedFormat {
                bestFormat = stabilizedFormat
            }
            device.activeFormat = bestFormat!
                
            Logger.shared.log("Camera", "Selected format:")
            Logger.shared.log("Camera", bestFormat!.description)
        } else {
            Logger.shared.log("Camera", "No format selected")
        }
    }
    
    func transaction(_ device: AVCaptureDevice, update: (AVCaptureDevice) -> Void) {
        if let _ = try? device.lockForConfiguration() {
            update(device)
            device.unlockForConfiguration()
        }
    }
    
    private func subscribeForChanges(_ device: AVCaptureDevice) {
        NotificationCenter.default.addObserver(self, selector: #selector(self.subjectAreaChanged), name: Notification.Name.AVCaptureDeviceSubjectAreaDidChange, object: device)
    }

    private func unsubscribeFromChanges(_ device: AVCaptureDevice) {
        NotificationCenter.default.removeObserver(self, name: Notification.Name.AVCaptureDeviceSubjectAreaDidChange, object: device)
    }
    
    @objc private func subjectAreaChanged() {
        if let queue = self.queue {
            queue.async { [weak self] in
                self?.setFocusPoint(CGPoint(x: 0.5, y: 0.5), focusMode: .continuousAutoFocus, exposureMode: .continuousAutoExposure, monitorSubjectAreaChange: false)
            }
        } else {
            self.setFocusPoint(CGPoint(x: 0.5, y: 0.5), focusMode: .continuousAutoFocus, exposureMode: .continuousAutoExposure, monitorSubjectAreaChange: false)
        }
    }
    
    private(set) var fps: Double = defaultFPS
    
    func setFps(_ fps: Double) {
        guard let device = self.videoDevice, let targetFPS = device.actualFPS(Double(fps)) else {
            return
        }
        self.fps = targetFPS.fps
        self.transaction(device) { device in
            device.activeVideoMinFrameDuration = targetFPS.duration
            device.activeVideoMaxFrameDuration = targetFPS.duration
        }
    }
    
    var isTorchAvailable: Signal<Bool, NoError> {
        return self.videoDevicePromise.get()
        |> mapToSignal { device -> Signal<Bool, NoError> in
            return Signal { subscriber in
                guard let device else {
                    return EmptyDisposable
                }
                subscriber.putNext(device.isFlashAvailable)
                let observer = device.observe(\.isFlashAvailable, options: [.new], changeHandler: { device, _ in
                    subscriber.putNext(device.isFlashAvailable)
                })
                return ActionDisposable {
                    observer.invalidate()
                }
            }
            |> distinctUntilChanged
        }
    }
    
    var isAdjustingFocus: Signal<Bool, NoError> {
        return self.videoDevicePromise.get()
        |> mapToSignal { device -> Signal<Bool, NoError> in
            return Signal { subscriber in
                guard let device else {
                    return EmptyDisposable
                }
                subscriber.putNext(device.isAdjustingFocus)
                let observer = device.observe(\.isAdjustingFocus, options: [.new], changeHandler: { device, _ in
                    subscriber.putNext(device.isAdjustingFocus)
                })
                return ActionDisposable {
                    observer.invalidate()
                }
            }
            |> distinctUntilChanged
        }
    }
    
    private(set) var focusPoint = CGPoint(x: 0.5, y: 0.5)
    
    func setFocusPoint(_ point: CGPoint, focusMode: Camera.FocusMode, exposureMode: Camera.ExposureMode, monitorSubjectAreaChange: Bool) {
        guard let device = self.videoDevice else {
            return
        }
        self.focusPoint = point
        self.transaction(device) { device in
            if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(exposureMode) {
                device.exposurePointOfInterest = point
                device.exposureMode = exposureMode
            }
            if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(focusMode) {
                device.focusPointOfInterest = point
                device.focusMode = focusMode
            }
            
            device.isSubjectAreaChangeMonitoringEnabled = monitorSubjectAreaChange
            
            if abs(device.exposureTargetBias) > 0.0 {
                device.setExposureTargetBias(0.0)
            }
        }
    }
    
    func setExposureTargetBias(_ bias: Float) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            let extremum = (bias >= 0) ? device.maxExposureTargetBias : device.minExposureTargetBias;
            let value = abs(bias) * extremum * 0.85
            device.setExposureTargetBias(value, completionHandler: nil)
        }
    }
    
    func setTorchActive(_ active: Bool) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            let torchMode: AVCaptureDevice.TorchMode = active ? .on : .off
            if device.isTorchModeSupported(torchMode) {
                device.torchMode = active ? .on : .off
            }
        }
    }
    
    func setTorchMode(_ flashMode: AVCaptureDevice.FlashMode) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            let torchMode: AVCaptureDevice.TorchMode
            switch flashMode {
            case .on:
                torchMode = .on
            case .off:
                torchMode = .off
            case .auto:
                torchMode = .auto
            @unknown default:
                torchMode = .off
            }
            if device.isTorchModeSupported(torchMode) {
                device.torchMode = torchMode
            }
        }
    }
    
    func setZoomLevel(_ zoomLevel: CGFloat) {
        guard let device = self.videoDevice else {
            return
        }
        let previousFactor = device.videoZoomFactor
        let target = self.clampedZoomFactor(device.neutralZoomFactor + zoomLevel, for: device)
        // The zoom control emits about sixty of these a second, and at the ends of its travel they
        // ask for a factor the device is already at. Locking the device to write back the value it
        // already holds buys nothing.
        guard device.isRampingVideoZoom || abs(previousFactor - target) > 0.0001 else {
            return
        }
        self.transaction(device) { device in
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = target
        }
    }
    
    func setZoomDelta(_ zoomDelta: CGFloat) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            device.cancelVideoZoomRamp()
            let target = device.videoZoomFactor * zoomDelta
            device.videoZoomFactor = self.clampedZoomFactor(target, for: device)
        }
    }
    
    func setZoomScale(_ zoomScale: CGFloat) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            device.cancelVideoZoomRamp()
            let target = device.neutralZoomFactor * zoomScale
            device.videoZoomFactor = self.clampedZoomFactor(target, for: device)
        }
    }

    var zoomFactor: CGFloat? {
        return self.videoDevice?.videoZoomFactor
    }

    func setZoomFactor(_ zoomFactor: CGFloat) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = self.clampedZoomFactor(zoomFactor, for: device)
        }
    }

    func rampZoom(_ zoomLevel: CGFloat, rate: CGFloat) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            let target = self.clampedZoomFactor(zoomLevel, for: device)
            device.cancelVideoZoomRamp()
            device.ramp(toVideoZoomFactor: target, withRate: Float(rate))
        }
    }
    
    func resetZoom(neutral: Bool = true) {
        guard let device = self.videoDevice else {
            return
        }
        self.transaction(device) { device in
            device.cancelVideoZoomRamp()
            let target = neutral ? device.neutralZoomFactor : device.minAvailableVideoZoomFactor
            device.videoZoomFactor = self.clampedZoomFactor(target, for: device)
        }
    }

    /// What the currently selected device can zoom to, in user-facing multipliers. Nil while no
    /// device is configured; recomputed by the caller after every reconfiguration, because a flip
    /// to the front camera is a different piece of hardware with a different range.
    var zoomRange: Camera.ZoomRange? {
        guard let device = self.videoDevice else {
            return nil
        }
        return CameraDevice.zoomRange(for: device, position: self.position)
    }

    static func zoomRange(for device: AVCaptureDevice, position: Camera.Position) -> Camera.ZoomRange {
        let neutral = max(1.0, device.neutralZoomFactor)
        let minimumFactor = max(1.0, device.minAvailableVideoZoomFactor)
        let maximumFactor = max(minimumFactor, device.maxAvailableVideoZoomFactor)

        let minimum = minimumFactor / neutral
        let reportedMaximum = maximumFactor / neutral

        func rounded(_ value: CGFloat) -> CGFloat {
            return (value * 10.0).rounded() / 10.0
        }

        var presets: [CGFloat] = []
        if minimum < 0.95 {
            presets.append(rounded(minimum))
        }
        presets.append(1.0)
        if #available(iOS 13.0, *) {
            for value in device.virtualDeviceSwitchOverVideoZoomFactors {
                // The switch-over into the wide lens is the neutral factor itself, so it lands on
                // 1.0 and is already in the list.
                let displayed = CGFloat(value.doubleValue) / neutral
                if displayed > 1.05 && displayed <= reportedMaximum {
                    presets.append(rounded(displayed))
                }
            }
        }

        // What the hardware reports is the whole digital range — 47× on the back camera of a 13 Pro
        // Max and 93× on its front one — and the picture is unusable long before that. The system
        // camera stops three steps past the longest lens (9× on that device, which is exactly what
        // Apple lists as its digital maximum), so stop there too, and never below 5× for a camera
        // that has a single lens to multiply.
        let longestLens = presets.max() ?? 1.0
        let maximum = min(reportedMaximum, max(longestLens * 3.0, 5.0))

        // The front camera has no second lens to switch to, so nothing above 1× would be offered as
        // a tap. Give it the same two steps the system camera puts on a single-lens sensor — they
        // are crops, not lenses, but they are the ones worth reaching for.
        if position == .front {
            for value in [2.0 as CGFloat, 5.0 as CGFloat] where value <= maximum + 0.05 && !presets.contains(value) {
                presets.append(value)
            }
        }

        return Camera.ZoomRange(minimum: minimum, maximum: maximum, neutralFactor: neutral, presets: presets)
    }

    private func clampedZoomFactor(_ value: CGFloat, for device: AVCaptureDevice) -> CGFloat {
        let minimum = max(1.0, device.minAvailableVideoZoomFactor)
        let maximum = max(minimum, device.maxAvailableVideoZoomFactor)
        return min(maximum, max(minimum, value))
    }
}

private func cameraFormatDescriptor(_ format: AVCaptureDevice.Format, index: Int) -> CameraFormatDescriptor {
    let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
    var hasSecondaryZoomLevels = false
    var maxPhotoDimensions: [CameraFormatDescriptor.Dimensions] = []
    if #available(iOS 16.0, *) {
        hasSecondaryZoomLevels = !format.secondaryNativeResolutionZoomFactors.isEmpty
        maxPhotoDimensions = format.supportedMaxPhotoDimensions.map { CameraFormatDescriptor.Dimensions(width: $0.width, height: $0.height) }
    } else {
        let highResolution = format.highResolutionStillImageDimensions
        maxPhotoDimensions = [CameraFormatDescriptor.Dimensions(width: highResolution.width, height: highResolution.height)]
    }
    return CameraFormatDescriptor(
        index: index,
        dimensions: CameraFormatDescriptor.Dimensions(width: dimensions.width, height: dimensions.height),
        isVideoRange420: subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        maxFrameRates: format.videoSupportedFrameRateRanges.map { $0.maxFrameRate },
        hasSecondaryZoomLevels: hasSecondaryZoomLevels,
        isHighPhotoQualitySupported: format.isHighPhotoQualitySupported,
        maxPhotoDimensions: maxPhotoDimensions
    )
}
