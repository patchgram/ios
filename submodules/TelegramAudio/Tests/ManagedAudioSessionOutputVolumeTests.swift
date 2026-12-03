import XCTest
import TelegramAudio

/// The "device is muted" prompt for voice and video messages fires only at a volume of exactly
/// zero. A quiet volume below one percent is still audible, and the prompt's volume-slider nudge
/// used to round it down to zero, muting the phone from inside the app.
final class ManagedAudioSessionOutputVolumeTests: XCTestCase {
    func testZeroVolumeIsMuted() {
        XCTAssertTrue(managedAudioSessionOutputVolumeIsMuted(0.0))
    }

    func testQuietVolumeIsNotMuted() {
        XCTAssertFalse(managedAudioSessionOutputVolumeIsMuted(0.005))
        XCTAssertFalse(managedAudioSessionOutputVolumeIsMuted(0.01))
        XCTAssertFalse(managedAudioSessionOutputVolumeIsMuted(1.0 / 16.0))
    }
}
