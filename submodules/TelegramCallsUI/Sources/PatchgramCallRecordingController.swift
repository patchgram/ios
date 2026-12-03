import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import TelegramVoip
import PatchgramCallRecording

// Owns one in-progress call recording. `start` kicks off the native two-track WAV capture; `stop` (or
// call termination) ends capture and, off the main thread, mixes the tracks and saves the result to the
// shared recordings store.
//
// Reliability: the capture WAVs live in the store's scratch directory (not tmp, which the system may
// empty mid-call), a pending-session sidecar is written at start, and the mix runs under a background
// task so ending a call and immediately leaving the app doesn't suspend the process mid-mix. If the
// process still dies before the mix finishes, PatchgramCallRecordingSalvage completes the recording
// from the sidecar on the next launch.
final class PatchgramCallRecordingController {
    private struct Session {
        let recordingId: String
        let peerId: Int64
        let peerName: String
        let peerUsername: String?
        let isGroupCall: Bool
        let micURL: URL
        let playoutURL: URL
        let startDate: Date
        let format: PatchgramCallRecordingFormat
        let capture: PatchgramCallRecordingVoiceCapture
        let audioDevice: OngoingCallContext.AudioDevice
    }

    private var session: Session?
    private var premiumAccessDisposable: Disposable?

    init() {
        self.premiumAccessDisposable = (PatchgramRuntime.premiumAccessSignal
        |> deliverOnMainQueue).start(next: { [weak self] active in
            if !active { self?.stop() }
        })
    }

    deinit {
        self.premiumAccessDisposable?.dispose()
    }
    // Group-call participants accumulated while recording (union, kept fresh via updateParticipants).
    private var participants: [PatchgramCallParticipant] = []

    var isRecording: Bool {
        return self.session != nil
    }

    // Group-call only: replace the accumulated participant set (the caller unions members over time).
    func updateParticipants(_ participants: [PatchgramCallParticipant]) {
        guard let session = self.session else {
            return
        }
        self.participants = participants
        // Keep the sidecar current so a salvage saves the same participant list a normal stop would.
        PatchgramCallRecordingStore.savePendingRecording(self.pendingRecording(for: session, participants: participants))
    }

    private func pendingRecording(for session: Session, participants: [PatchgramCallParticipant]) -> PatchgramPendingCallRecording {
        return PatchgramPendingCallRecording(
            id: session.recordingId,
            peerId: session.peerId,
            peerName: session.peerName,
            peerUsername: session.peerUsername,
            isGroupCall: session.isGroupCall,
            date: Int32(session.startDate.timeIntervalSince1970),
            format: session.format.rawValue,
            voiceCapture: session.capture.rawValue,
            participants: session.isGroupCall ? participants : nil
        )
    }

    func start(audioDevice: OngoingCallContext.AudioDevice, peerId: Int64, peerName: String, peerUsername: String?, isGroupCall: Bool = false) {
        guard PatchgramRuntime.hasPremiumFeature(.calls) else { return }
        self.participants = []
        guard self.session == nil else {
            return
        }
        let recordingId = UUID().uuidString
        let scratch = PatchgramCallRecordingStore.scratchDirectory()
        let micURL = scratch.appendingPathComponent(recordingId + "-mic.wav")
        let playoutURL = scratch.appendingPathComponent(recordingId + "-playout.wav")
        let session = Session(
            recordingId: recordingId,
            peerId: peerId,
            peerName: peerName,
            peerUsername: peerUsername,
            isGroupCall: isGroupCall,
            micURL: micURL,
            playoutURL: playoutURL,
            startDate: Date(),
            // Snapshotted here rather than read at stop, and persisted in the sidecar, so a salvage
            // after a crash produces exactly the file a normal stop would have.
            format: PatchgramCallRecordingFormat(rawValue: PatchgramRuntime.callRecordingFormat) ?? .m4a,
            capture: PatchgramCallRecordingVoiceCapture(rawValue: PatchgramRuntime.callRecordingVoiceCapture) ?? .everyone,
            audioDevice: audioDevice
        )
        PatchgramCallRecordingSalvage.setActive(true, id: recordingId)
        PatchgramCallRecordingStore.savePendingRecording(self.pendingRecording(for: session, participants: []))
        audioDevice.startCallRecording(micPath: micURL.path, playoutPath: playoutURL.path)
        self.session = session
    }

    func stop() {
        guard let session = self.session else {
            return
        }
        self.session = nil
        session.audioDevice.stopCallRecording()

        let startTimestamp = Int32(session.startDate.timeIntervalSince1970)
        let participants = session.isGroupCall ? self.participants : nil
        self.participants = []

        // The mix of a long call takes real time; without this the process is suspended the moment
        // the user leaves the app after hanging up, and the recording sits unfinished until the
        // next launch's salvage — or is lost with tmp on older builds.
        var backgroundTaskId = UIBackgroundTaskIdentifier.invalid
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "PatchgramCallRecordingMix", expirationHandler: {
            if backgroundTaskId != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTaskId)
                backgroundTaskId = .invalid
            }
        })
        DispatchQueue.global(qos: .utility).async {
            let fileName = session.recordingId + "." + session.format.fileExtension
            // Mixed into the scratch directory the mic and playout captures already live in, then
            // encrypted into the store — the recording never lands unencrypted where it is kept.
            let outputURL = PatchgramCallRecordingStore.scratchDirectory().appendingPathComponent(fileName)
            if let duration = PatchgramCallRecordingMixer.mix(micURL: session.micURL, playoutURL: session.playoutURL, outputURL: outputURL, format: session.format, capture: session.capture), duration > 0.1,
               PatchgramCallRecordingStore.storeRecording(from: outputURL, fileName: fileName) {
                let info = PatchgramCallRecordingInfo(
                    id: session.recordingId,
                    peerId: session.peerId,
                    peerName: session.peerName,
                    date: startTimestamp,
                    duration: duration,
                    fileName: fileName,
                    format: session.format.fileExtension,
                    voiceCapture: session.capture.rawValue,
                    peerUsername: session.peerUsername,
                    isGroupCall: session.isGroupCall,
                    participants: participants
                )
                PatchgramCallRecordingStore.save(info)
                PatchgramCallRecordingStore.removePendingRecording(id: session.recordingId)
            } else {
                // Mix failed here — keep the captures and the sidecar so the next launch's salvage
                // gets one more attempt (it cleans up if it fails too).
                try? FileManager.default.removeItem(at: outputURL)
            }
            PatchgramCallRecordingSalvage.setActive(false, id: session.recordingId)
            DispatchQueue.main.async {
                if backgroundTaskId != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTaskId)
                    backgroundTaskId = .invalid
                }
            }
        }
    }
}
