import Foundation
import UIKit
import XCTest
import MediaEditor
import ChatMediaEditorScreen

/// Patchgram: the sound button cycles sound, muted video, GIF; the round button goes in and out of a round video.
final class PatchgramVideoSendButtonsTests: XCTestCase {
    func testSoundButtonCycle() {
        var state = (muted: false, mode: PatchgramVideoSendMode.standard)
        state = chatMediaEditorNextVideoSound(muted: state.muted, mode: state.mode)
        XCTAssertTrue(state.muted)
        XCTAssertEqual(state.mode, .mutedVideo)
        state = chatMediaEditorNextVideoSound(muted: state.muted, mode: state.mode)
        XCTAssertTrue(state.muted)
        XCTAssertEqual(state.mode, .standard) // GIF
        state = chatMediaEditorNextVideoSound(muted: state.muted, mode: state.mode)
        XCTAssertFalse(state.muted)
        XCTAssertEqual(state.mode, .standard)
    }

    func testSoundButtonLeavesRound() {
        let fromLoud = chatMediaEditorNextVideoSound(muted: false, mode: .round)
        XCTAssertTrue(fromLoud.muted)
        XCTAssertEqual(fromLoud.mode, .mutedVideo)
        let fromSilent = chatMediaEditorNextVideoSound(muted: true, mode: .round)
        XCTAssertTrue(fromSilent.muted)
        XCTAssertEqual(fromSilent.mode, .standard)
    }

    func testRoundButton() {
        // A GIF turns into a round video with sound; a muted video stays silent.
        let fromGif = chatMediaEditorToggledRoundVideo(muted: true, mode: .standard)
        XCTAssertFalse(fromGif.muted)
        XCTAssertEqual(fromGif.mode, .round)
        let fromMuted = chatMediaEditorToggledRoundVideo(muted: true, mode: .mutedVideo)
        XCTAssertTrue(fromMuted.muted)
        XCTAssertEqual(fromMuted.mode, .round)
        // Leaving a silent round keeps it a muted video rather than turning it into a GIF.
        let off = chatMediaEditorToggledRoundVideo(muted: true, mode: .round)
        XCTAssertTrue(off.muted)
        XCTAssertEqual(off.mode, .mutedVideo)
        let offLoud = chatMediaEditorToggledRoundVideo(muted: false, mode: .round)
        XCTAssertFalse(offLoud.muted)
        XCTAssertEqual(offLoud.mode, .standard)
    }

    func testRoundButtonFrame() {
        let mute = CGRect(x: 16.0, y: 500.0, width: 40.0, height: 40.0)
        XCTAssertEqual(chatMediaEditorRoundButtonFrame(muteButtonFrame: mute, toolbarSide: nil), CGRect(x: 16.0, y: 455.0, width: 40.0, height: 40.0))
        XCTAssertEqual(chatMediaEditorRoundButtonFrame(muteButtonFrame: mute, toolbarSide: .left), CGRect(x: 61.0, y: 500.0, width: 40.0, height: 40.0))
    }
}
