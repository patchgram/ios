import Foundation
import UIKit
import AVFoundation
import ImageIO
import SwiftSignalKit

public extension Camera {
    /// iPhone Duo (iOS 27.1+): which of the two user-facing cameras a session should use for `.front`.
    /// `.automatic` is the system's default front camera, which is what every other device gets.
    enum FrontCameraPreference: Equatable, CustomStringConvertible {
        case automatic
        /// The camera above the unfolded (inner) screen.
        case inner
        /// The camera above the cover (outer) screen.
        case outer

        public var description: String {
            switch self {
            case .automatic:
                return "automatic"
            case .inner:
                return "inner"
            case .outer:
                return "outer"
            }
        }
    }
}

/// The device type of the user-facing camera a preference asks for, or nil when it asks for none or the
/// system does not have one (before iOS 27.1). Such a camera may only be found with a discovery session.
public func cameraFrontDeviceType(for preference: Camera.FrontCameraPreference) -> AVCaptureDevice.DeviceType? {
    if #available(iOS 27.1, *) {
        switch preference {
        case .automatic:
            return nil
        case .inner:
            return .builtInInnerUltraWideCamera
        case .outer:
            return .builtInOuterUltraWideCamera
        }
    } else {
        return nil
    }
}

/// The user-facing camera a preference asks for, nil when there is none (the caller then picks the way it
/// always has). Only a `.front` camera qualifies: the rest of the capture code decides mirroring by position.
public func cameraFrontDevice(for preference: Camera.FrontCameraPreference) -> AVCaptureDevice? {
    guard let deviceType = cameraFrontDeviceType(for: preference) else {
        return nil
    }
    return AVCaptureDevice.DiscoverySession(deviceTypes: [deviceType], mediaType: .video, position: .front).devices.first
}

/// One line per video device the system offers, for device logs: type, position and unique id.
public func cameraVideoDevicesDescription() -> String {
    var deviceTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTelephotoCamera]
    if #available(iOS 13.0, *) {
        deviceTypes.append(contentsOf: [.builtInUltraWideCamera, .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera, .builtInTrueDepthCamera])
    }
    if #available(iOS 27.1, *) {
        deviceTypes.append(contentsOf: [.builtInInnerUltraWideCamera, .builtInOuterUltraWideCamera])
    }
    let devices = AVCaptureDevice.DiscoverySession(deviceTypes: deviceTypes, mediaType: .video, position: .unspecified).devices
    return devices.map { cameraDeviceDescription($0) }.joined(separator: "; ")
}

public func cameraDeviceDescription(_ device: AVCaptureDevice?) -> String {
    guard let device else {
        return "none"
    }
    return "\(device.deviceType.rawValue) position=\(device.position.rawValue) id=\(device.uniqueID)"
}

/// The rotation, in quarter turns, that a buffer delivered by a video data connection rotated by
/// `connectionAngle` still needs to be shown the way a preview rotated by `rotationAngle` shows it. Both angles
/// are degrees from the camera's native sensor orientation (`AVCaptureDevice.RotationCoordinator`); the
/// connection's own angle counts because some cameras deliver data already rotated by default.
public func cameraResidualQuarterTurns(rotationAngle: CGFloat, connectionAngle: CGFloat) -> Int {
    let turns = Int(((rotationAngle - connectionAngle) / 90.0).rounded())
    return ((turns % 4) + 4) % 4
}

/// The orientation a round video's source image is drawn with for a residual rotation in quarter turns. One
/// quarter turn is what every phone has always been cut with in portrait: `.right` for the back camera and
/// `.leftMirrored` for the front one. A front camera's picture is rotated upright first and then mirrored,
/// so the front orientations are the back ones flipped about the upright image's vertical axis.
public func cameraRoundVideoSourceOrientation(quarterTurns: Int, mirrored: Bool) -> CGImagePropertyOrientation {
    switch ((quarterTurns % 4) + 4) % 4 {
    case 0:
        return mirrored ? .upMirrored : .up
    case 1:
        return mirrored ? .leftMirrored : .right
    case 2:
        return mirrored ? .downMirrored : .down
    default:
        return mirrored ? .rightMirrored : .left
    }
}

/// iPhone Duo: follows `AVCaptureDevice.RotationCoordinator` for one capture device and the preview layer that
/// shows it, so the preview is level whichever screen the app is on and however the device is held, and keeps
/// the angle readable from any queue so the recorder can cut the clip the way the preview shows it.
///
/// UIKit's interface orientation is not in the camera's frame on the Duo's inner screen (unfolded portrait
/// reports `.portraitUpsideDown`), so the 1:1 interface-orientation-to-video-orientation mapping the preview
/// views use everywhere else is wrong there; the coordinator knows how each camera is mounted.
///
/// `attach`, `reapply` and `detach` belong to the camera's configuration queue. The coordinator delivers its
/// updates on the main queue; `apply` always runs on the main queue.
public final class CameraRotationTracker {
    /// The last horizon-level preview angle in degrees, nil until a coordinator has reported one.
    public let previewAngle = Atomic<CGFloat?>(value: nil)

    private let label: String
    private let log: (String) -> Void
    private var coordinator: AnyObject?
    private var observation: NSKeyValueObservation?
    private var apply: ((CGFloat) -> Void)?

    public init(label: String, log: @escaping (String) -> Void) {
        self.label = label
        self.log = log
    }

    deinit {
        self.observation?.invalidate()
    }

    /// Starts following `device` as shown in `previewLayer`, replacing whatever was followed before. Call it
    /// after the device's input is in the session, and again whenever the device changes.
    public func attach(device: AVCaptureDevice?, previewLayer: CALayer?, apply: @escaping (CGFloat) -> Void) {
        self.detach()
        guard #available(iOS 17.0, *), let device else {
            return
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        self.coordinator = coordinator
        self.apply = apply

        let angle = coordinator.videoRotationAngleForHorizonLevelPreview
        let _ = self.previewAngle.swap(angle)
        self.log("\(self.label): attached \(cameraDeviceDescription(device)), preview=\(angle), capture=\(coordinator.videoRotationAngleForHorizonLevelCapture), hasLayer=\(previewLayer != nil)")

        let previewAngle = self.previewAngle
        let label = self.label
        let log = self.log
        self.observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            let previous = previewAngle.swap(angle)
            if previous != angle {
                log("\(label): preview angle \(previous.map { "\($0)" } ?? "nil") -> \(angle), capture=\(coordinator.videoRotationAngleForHorizonLevelCapture)")
            }
            Queue.mainQueue().async {
                apply(angle)
            }
        }
        Queue.mainQueue().async {
            apply(angle)
        }
    }

    /// Applies the current angle again: a preview layer's connection is rebuilt whenever the session's inputs
    /// change, and a rebuilt connection starts at its default rotation.
    public func reapply() {
        guard let apply = self.apply, let angle = self.previewAngle.with({ $0 }) else {
            return
        }
        Queue.mainQueue().async {
            apply(angle)
        }
    }

    /// Stops following. The last angle stays readable, so frames still in flight keep the rotation they were
    /// shown with.
    public func detach() {
        self.observation?.invalidate()
        self.observation = nil
        self.coordinator = nil
        self.apply = nil
    }
}

/// Sets a preview layer's rotation to a coordinator's angle, if its connection exists and supports it.
public func cameraApplyPreviewRotation(_ angle: CGFloat, to previewLayer: AVCaptureVideoPreviewLayer) {
    guard #available(iOS 17.0, *), let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) else {
        return
    }
    if connection.videoRotationAngle != angle {
        connection.videoRotationAngle = angle
    }
    previewLayer.removeAllAnimations()
}
