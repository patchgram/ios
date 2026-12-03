import XCTest
@testable import ChatMessageItemCommon

/// Patchgram: a full-width bubble (a channel post) keeps the whole width on a phone and is as wide as an ordinary
/// bubble, at most `chatMessageWideFullWidthBubbleMaxWidth`, on anything wider.
final class ChatMessageWideBubbleWidthTests: XCTestCase {
    private let compactFill = ChatMessageItemWidthFill(compactInset: 36.0, compactWidthBoundary: 500.0, freeMaximumFillFactor: 0.85)
    private let regularFill = ChatMessageItemWidthFill(compactInset: 36.0, compactWidthBoundary: 500.0, freeMaximumFillFactor: 0.65)

    func testPhoneKeepsTheFullWidth() {
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(402.0 - 45.0, baseWidth: 402.0, widthFill: self.compactFill), 357.0)
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(440.0 - 45.0, baseWidth: 440.0, widthFill: self.compactFill), 395.0)
        // iPhone Duo folded: the band beside the side strip.
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(382.0 - 45.0, baseWidth: 382.0, widthFill: self.compactFill), 337.0)
    }

    func testDuoUnfoldedPortraitStopsAtTheMaximum() {
        // 669pt less the side column.
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(609.0 - 45.0, baseWidth: 609.0, widthFill: self.compactFill), chatMessageWideFullWidthBubbleMaxWidth)
    }

    func testJustPastAPhoneIsAsWideAsABubble() {
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(520.0 - 45.0, baseWidth: 520.0, widthFill: self.regularFill), floor(520.0 * 0.65))
    }

    func testWideLayoutsStopAtTheMaximum() {
        // iPhone Duo unfolded landscape beside its side column, and an iPad chat.
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(808.0 - 45.0, baseWidth: 808.0, widthFill: self.regularFill), chatMessageWideFullWidthBubbleMaxWidth)
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(1180.0 - 3.0, baseWidth: 1180.0, widthFill: self.regularFill), chatMessageWideFullWidthBubbleMaxWidth)
    }

    func testANarrowerWidthIsNotWidened() {
        XCTAssertEqual(chatMessageFullWidthBubbleWidth(300.0, baseWidth: 900.0, widthFill: self.regularFill), 300.0)
    }
}
