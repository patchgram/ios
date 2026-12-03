import Foundation
import UIKit
import AVFoundation
import CoreMedia
import SwiftSignalKit

public enum Camera {
    public typealias Preset = AVCaptureSession.Preset
    public typealias Position = AVCaptureDevice.Position
    public typealias FocusMode = AVCaptureDevice.FocusMode
    public typealias ExposureMode = AVCaptureDevice.ExposureMode
    public typealias FlashMode = AVCaptureDevice.FlashMode

    public struct CollageGrid: Hashable {
        public struct Row: Hashable {
            public let columns: Int

            public init(columns: Int) {
                self.columns = columns
            }
        }

        public let rows: [Row]

        public init(rows: [Row]) {
            self.rows = rows
        }

        public var count: Int {
            return self.rows.reduce(0) { $0 + $1.columns }
        }
    }

    public struct ZoomRange: Equatable {
        /// The lowest selectable multiplier (0.5 on a device whose widest lens is an ultra-wide).
        public let minimum: CGFloat
        /// The highest selectable multiplier, digital zoom included.
        public let maximum: CGFloat
        /// The device's own `videoZoomFactor` that corresponds to a multiplier of 1.0. Multiplying
        /// by it converts a user-facing multiplier back into what `setZoomLevel` expects.
        public let neutralFactor: CGFloat
        /// The lens positions worth offering as taps — always 1.0, plus the ultra-wide below it and
        /// every switch-over point above it.
        public let presets: [CGFloat]

        public init(minimum: CGFloat, maximum: CGFloat, neutralFactor: CGFloat, presets: [CGFloat]) {
            self.minimum = minimum
            self.maximum = maximum
            self.neutralFactor = neutralFactor
            self.presets = presets
        }
    }

    public struct Configuration {
        public let preset: Preset
        public let position: Position
        public let isDualEnabled: Bool
        public let audio: Bool
        public let photo: Bool
        public let metadata: Bool
        public let preferWide: Bool
        public let preferLowerFramerate: Bool
        public let reportAudioLevel: Bool
        public let isRoundVideo: Bool
        /// iPhone Duo: drive the preview's rotation from `AVCaptureDevice.RotationCoordinator` and cut a round
        /// video at the angle the preview shows (see `CameraRotationTracker`). Off everywhere else, which keeps
        /// the interface-orientation mapping and the fixed portrait cut.
        public let usesRotationCoordinator: Bool
        /// iPhone Duo (iOS 27.1+): which user-facing camera `.front` means. `.automatic` everywhere else.
        public let frontCameraPreference: Camera.FrontCameraPreference
        public let captureMode: CameraCaptureMode?

        public init(
            preset: Preset,
            position: Position,
            isDualEnabled: Bool = false,
            audio: Bool,
            photo: Bool,
            metadata: Bool,
            preferWide: Bool = false,
            preferLowerFramerate: Bool = false,
            reportAudioLevel: Bool = false,
            isRoundVideo: Bool = false,
            usesRotationCoordinator: Bool = false,
            frontCameraPreference: Camera.FrontCameraPreference = .automatic,
            captureMode: CameraCaptureMode? = nil
        ) {
            self.preset = preset
            self.position = position
            self.isDualEnabled = isDualEnabled
            self.audio = audio
            self.photo = photo
            self.metadata = metadata
            self.preferWide = preferWide
            self.preferLowerFramerate = preferLowerFramerate
            self.reportAudioLevel = reportAudioLevel
            self.isRoundVideo = isRoundVideo
            self.usesRotationCoordinator = usesRotationCoordinator
            self.frontCameraPreference = frontCameraPreference
            self.captureMode = captureMode
        }
    }

    public enum ModeChange: Equatable {
        case none
        case position
        case dualCamera
        case captureMode
    }
}

public protocol CameraProtocol: AnyObject {
    var metrics: Camera.Metrics { get }
    var captureError: Signal<CameraRecordingError, NoError> { get }
    var zoomRange: Signal<Camera.ZoomRange?, NoError> { get }
    var positionChangeCompleted: Signal<Int, NoError> { get }

    func startCapture()
    func stopCapture(invalidate: Bool)

    var position: Signal<Camera.Position, NoError> { get }
    func togglePosition()
    func setPosition(_ position: Camera.Position)
    func setDualCameraEnabled(_ enabled: Bool)
    /// iPhone Duo: switches `.front` to the user-facing camera of the display the app is now on. A no-op for
    /// a camera that does not support it.
    func setFrontCameraPreference(_ preference: Camera.FrontCameraPreference)
    func setCaptureMode(_ mode: CameraCaptureMode) -> Signal<Void, NoError>

    func setCaptureOrientation(_ orientation: CameraVideoOrientation?)
    func takePhoto() -> Signal<PhotoCaptureResult, NoError>
    func startRecording() -> Signal<CameraRecordingData, CameraRecordingError>
    func startRecording(captureMode: CameraCaptureMode) -> Signal<CameraRecordingData, CameraRecordingError>
    func stopRecording() -> Signal<VideoCaptureResult, NoError>

    func focus(at point: CGPoint, autoFocus: Bool)
    func setFps(_ fps: Double)
    func setFlashMode(_ flashMode: Camera.FlashMode)
    func setZoomLevel(_ zoomLevel: CGFloat)
    func setZoomDelta(_ zoomDelta: CGFloat)
    func setZoomScale(_ zoomScale: CGFloat)
    func beginExposureTargetBiasChange()
    func setExposureTargetBias(_ bias: CGFloat)
    func endExposureTargetBiasChange()
    func rampZoom(_ zoomLevel: CGFloat, rate: CGFloat)
    func setTorchActive(_ active: Bool)

    var hasTorch: Signal<Bool, NoError> { get }
    var isFlashActive: Signal<Bool, NoError> { get }
    var flashMode: Signal<Camera.FlashMode, NoError> { get }

    func setMainVideoOutput(_ output: CameraVideoOutput?)
    func setAdditionalVideoOutput(_ output: CameraVideoOutput?)
    func attachSimplePreviewView(_ view: CameraSimplePreviewView)

    var detectedCodes: Signal<[CameraCode], NoError> { get }
    var audioLevel: Signal<Float, NoError> { get }
    var transitionImage: Signal<UIImage?, NoError> { get }
    var modeChange: Signal<Camera.ModeChange, NoError> { get }
}

public extension CameraProtocol {
    var captureError: Signal<CameraRecordingError, NoError> { .never() }
    var zoomRange: Signal<Camera.ZoomRange?, NoError> { .single(nil) }
    var positionChangeCompleted: Signal<Int, NoError> { .never() }

    func setFrontCameraPreference(_ preference: Camera.FrontCameraPreference) {
    }

    func stopCapture() {
        self.stopCapture(invalidate: false)
    }

    func focus(at point: CGPoint) {
        self.focus(at: point, autoFocus: true)
    }
}

public protocol CameraSimplePreviewView: UIView {
    var isEnabled: Bool { get set }
    @available(iOS 13.0, *)
    var isPreviewing: Signal<Bool, NoError> { get }

    func removePlaceholder(delay: Double)
    func resetPlaceholder(front: Bool)
    func cameraPoint(for location: CGPoint) -> CGPoint
}

public extension CameraSimplePreviewView {
    func removePlaceholder() {
        self.removePlaceholder(delay: 0.0)
    }
}

public protocol CameraImpl: AnyObject {
    var isIpad: Bool { get }

    func isDualCameraSupported(forRoundVideo: Bool) -> Bool
    func makeCamera(
        configuration: Camera.Configuration,
        previewView: CameraSimplePreviewView?,
        secondaryPreviewView: CameraSimplePreviewView?
    ) -> CameraProtocol
    func makeCameraSimplePreviewView(frame: CGRect, main: Bool, roundVideo: Bool) -> CameraSimplePreviewView
}

public final class CameraHolder {
    public let camera: CameraProtocol
    public let previewView: CameraSimplePreviewView
    public let parentView: UIView
    public let restore: () -> Void

    public init(
        camera: CameraProtocol,
        previewView: CameraSimplePreviewView,
        parentView: UIView,
        restore: @escaping () -> Void
    ) {
        self.camera = camera
        self.previewView = previewView
        self.parentView = parentView
        self.restore = restore
    }
}

public struct CameraRecordingData {
    public let duration: Double
    public let filePath: String

    public init(duration: Double, filePath: String) {
        self.duration = duration
        self.filePath = filePath
    }
}

public enum CameraRecordingError: Error {
    case cameraUnavailable
    case recordingFailed
    case videoRecorderInitializationError
    case audioInitializationError
}

public final class CameraVideoOutput {
    private let sink: (CMSampleBuffer, Bool) -> Void

    public init(sink: @escaping (CMSampleBuffer, Bool) -> Void) {
        self.sink = sink
    }

    public func push(_ buffer: CMSampleBuffer, mirror: Bool) {
        self.sink(buffer, mirror)
    }
}
