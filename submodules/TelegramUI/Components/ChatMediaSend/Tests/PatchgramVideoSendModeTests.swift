import Foundation
import UIKit
import XCTest
import TelegramCore
import MediaEditor
@testable import ChatMediaSend

/// Patchgram's video send modes in the 13.2 chat editor: a muted video kept as a video, and a round video.
final class PatchgramVideoSendModeTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))

    private func values(width: Int32 = 1920, height: Int32 = 1080) -> MediaEditorValues {
        return chatMediaEditorValues(peerId: self.peerId, originalDimensions: PixelDimensions(width: width, height: height), qualityPreset: .compressedHigh)
    }

    func testMutedVideoIsNotAGif() {
        let gif = self.values().withUpdatedVideoIsMuted(true)
        XCTAssertTrue(chatMediaSendVideoIsGif(gif))
        XCTAssertEqual(chatMediaSendVideoSendValues(gif, duration: 10.0).qualityPreset, .animation)

        let muted = gif.withUpdatedPatchgramVideoSendMode(.mutedVideo)
        XCTAssertFalse(chatMediaSendVideoIsGif(muted))
        let sendValues = chatMediaSendVideoSendValues(muted, duration: 10.0)
        XCTAssertEqual(sendValues.qualityPreset, .compressedHigh)
        XCTAssertTrue(sendValues.videoIsMuted)
    }

    func testRoundTakesCentredSquareAndCapsDuration() {
        let round = self.values().withUpdatedPatchgramVideoSendMode(.round)
        let sendValues = chatMediaSendVideoSendValues(round, duration: 90.0)
        XCTAssertEqual(sendValues.qualityPreset, .videoMessage)
        XCTAssertEqual(sendValues.cropRect, CGRect(x: 420.0, y: 0.0, width: 1080.0, height: 1080.0))
        XCTAssertEqual(sendValues.videoTrimRange, 0.0 ..< 60.0)
        XCTAssertFalse(chatMediaSendVideoIsGif(sendValues.withUpdatedVideoIsMuted(true)))
    }

    func testRoundKeepsUserCropAndShortTrim() {
        let cropped = self.values().withUpdatedCrop(rect: CGRect(x: 100.0, y: 100.0, width: 400.0, height: 800.0), rotation: 0.0, orientation: nil, mirroring: false, perspective: .zero)
        let round = cropped.withUpdatedVideoTrimRange(5.0 ..< 20.0).withUpdatedPatchgramVideoSendMode(.round)
        let sendValues = chatMediaSendVideoSendValues(round, duration: 90.0)
        XCTAssertEqual(sendValues.cropRect, CGRect(x: 100.0, y: 300.0, width: 400.0, height: 400.0))
        XCTAssertEqual(sendValues.videoTrimRange, 5.0 ..< 20.0)
    }

    func testModeSurvivesEncodingAndUpdates() throws {
        let round = self.values().withUpdatedPatchgramVideoSendMode(.round).withUpdatedVideoIsMuted(true).withUpdatedQualityPreset(.compressedLow)
        XCTAssertEqual(round.patchgramVideoSendMode, .round)
        let decoded = try JSONDecoder().decode(MediaEditorValues.self, from: JSONEncoder().encode(round))
        XCTAssertEqual(decoded.patchgramVideoSendMode, .round)
        let standard = try JSONDecoder().decode(MediaEditorValues.self, from: JSONEncoder().encode(self.values()))
        XCTAssertEqual(standard.patchgramVideoSendMode, .standard)
    }

    func testModeCountsAsAnEdit() {
        XCTAssertFalse(chatMediaEditorValuesAreEdited(self.values(), baselineQualityPreset: .compressedHigh))
        XCTAssertTrue(chatMediaEditorValuesAreEdited(self.values().withUpdatedPatchgramVideoSendMode(.round), baselineQualityPreset: .compressedHigh))
    }
}
