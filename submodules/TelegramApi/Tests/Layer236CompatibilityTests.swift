import Foundation
import XCTest
@testable import TelegramApi

/// The client asks for layer 236 by default and for 240 behind Patchgram's experimental switch, with one schema (240's):
/// the engine reads the 236 ids of constructors that 240 only extended, and writes them while on 236 (`TLEngine.m`,
/// "Layer 236").
final class Layer236CompatibilityTests: XCTestCase {
    override func tearDown() {
        tlWritesLayer236ConstructorIds = false
        super.tearDown()
    }

    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    private func boxed(_ write: (Buffer) -> Void) -> Data {
        let buffer = Buffer()
        write(buffer)
        return buffer.makeData()
    }

    private func constructorId(_ data: Data) -> UInt32 {
        return data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    private func replacingConstructorId(_ data: Data, with id: UInt32) -> Data {
        var result = data
        withUnsafeBytes(of: id.littleEndian) { result.replaceSubrange(0 ..< 4, with: $0) }
        return result
    }

    private func roundVideo(displayMetadata: Api.VideoMessageDisplayMetadata?) -> Api.DocumentAttribute {
        var flags: Int32 = 1 << 0
        if displayMetadata != nil {
            flags |= 1 << 6
        }
        return .documentAttributeVideo(.init(flags: flags, duration: 3.5, w: 384, h: 384, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: displayMetadata))
    }

    func testLayer236VideoAttributeReadsWithTheLayer240Constructor() throws {
        let current = self.boxed { self.roundVideo(displayMetadata: nil).serialize($0, true) }
        XCTAssertEqual(self.constructorId(current), 0x34b22519)
        let parsed = try XCTUnwrap(Api.parse(Buffer(data: self.replacingConstructorId(current, with: 0x43c57c48))) as? Api.DocumentAttribute)
        guard case let .documentAttributeVideo(video) = parsed else {
            return XCTFail("Expected a video attribute")
        }
        XCTAssertEqual(video.w, 384)
        XCTAssertEqual(video.duration, 3.5)
        XCTAssertNil(video.displayMetadata)
        XCTAssertEqual(self.boxed { parsed.serialize($0, true) }, current)
    }

    /// A message of layer 236 (`message#7600b9d3`): its added fields hang on `flags2`, so this also checks that the
    /// engine finds that field by name.
    func testLayer236MessageReadsAndIsWrittenBackUnderItsId() throws {
        let raw = self.bytes(
            "d3 b9 00 76 00 00 00 00 00 00 00 00 05 00 00 00 " +
            "22 17 51 59 07 00 00 00 00 00 00 00 64 00 00 00 02 68 69 00"
        )
        let parsed = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.Message)
        guard case let .message(message) = parsed else {
            return XCTFail("Expected a message")
        }
        XCTAssertEqual(message.id, 5)
        XCTAssertEqual(message.date, 100)
        XCTAssertEqual(message.message, "hi")

        XCTAssertEqual(self.boxed { parsed.serialize($0, true) }, self.replacingConstructorId(raw, with: 0xf901a47e))
        tlWritesLayer236ConstructorIds = true
        XCTAssertEqual(self.boxed { parsed.serialize($0, true) }, raw)
    }

    func testLayer236WritesItsOwnIdsUnlessALayer240FieldIsSet() {
        tlWritesLayer236ConstructorIds = true
        XCTAssertEqual(self.constructorId(self.boxed { self.roundVideo(displayMetadata: nil).serialize($0, true) }), 0x43c57c48)
        let metadata: Api.VideoMessageDisplayMetadata = .videoMessageDisplayMetadata(.init(events: []))
        XCTAssertEqual(self.constructorId(self.boxed { self.roundVideo(displayMetadata: metadata).serialize($0, true) }), 0x34b22519)

        let (_, block, _) = Api.functions.contacts.block(flags: 0, untilDate: nil, id: .inputPeerSelf)
        XCTAssertEqual(self.constructorId(block.makeData()), 0x2e2e8734)
        let (_, blockUntil, _) = Api.functions.contacts.block(flags: 1 << 1, untilDate: 100, id: .inputPeerSelf)
        XCTAssertEqual(self.constructorId(blockUntil.makeData()), 0x74cf44fe)

        tlWritesLayer236ConstructorIds = false
        let (_, current, _) = Api.functions.contacts.block(flags: 0, untilDate: nil, id: .inputPeerSelf)
        XCTAssertEqual(self.constructorId(current.makeData()), 0x74cf44fe)
    }

    private func story(flags: Int32 = 1 << 3, views: Api.StoryViews?, paidReactionCount: Int32? = nil) -> Api.StoryItem {
        return .storyItem(.init(flags: flags, id: 9, date: 100, fromId: nil, fwdFrom: nil, expireDate: 200, caption: nil, entities: nil, media: .messageMediaEmpty, mediaAreas: nil, privacy: nil, views: views, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: paidReactionCount, sentPaidReactionPrivacy: nil))
    }

    /// A story of layer 236 with its views: both constructors have an older id, one inside the other.
    func testLayer236StoryReadsAndIsWrittenBackUnderItsIds() throws {
        let raw = self.bytes(
            "3c b9 a4 16 08 00 00 00 09 00 00 00 64 00 00 00 c8 00 00 00 20 63 ed 3d " +
            "d6 5c 59 8d 04 00 00 00 07 00 00 00 02 00 00 00"
        )
        let parsed = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.StoryItem)
        guard case let .storyItem(story) = parsed, case let .storyViews(views)? = story.views else {
            return XCTFail("Expected a story with views")
        }
        XCTAssertEqual(story.id, 9)
        XCTAssertEqual(views.viewsCount, 7)
        XCTAssertEqual(views.forwardsCount, 2)
        XCTAssertNil(story.sentPaidReactionCount)
        XCTAssertNil(views.paidUnlocksCount)

        let current = self.boxed { parsed.serialize($0, true) }
        XCTAssertEqual(self.constructorId(current), 0xe2ecc6cd)
        XCTAssertEqual(self.constructorId(Data(current.dropFirst(24))), 0x505b3e75)
        tlWritesLayer236ConstructorIds = true
        XCTAssertEqual(self.boxed { parsed.serialize($0, true) }, raw)
    }

    /// Layer 240's paid reactions and paid unlocks (`storyItem#e2ecc6cd`, which failed every difference with a story).
    func testLayer240StoryReadsItsPaidFields() throws {
        let views: Api.StoryViews = .storyViews(.init(flags: (1 << 5) | (1 << 6), viewsCount: 7, forwardsCount: nil, reactions: nil, reactionsCount: nil, topReactors: [.messageReactor(.init(flags: 0, peerId: nil, count: 3))], paidUnlocksCount: 4, recentViewers: nil))
        let data = self.boxed { self.story(flags: (1 << 3) | (1 << 21), views: views, paidReactionCount: 5).serialize($0, true) }
        let parsed = try XCTUnwrap(Api.parse(Buffer(data: data)) as? Api.StoryItem)
        guard case let .storyItem(story) = parsed, case let .storyViews(parsedViews)? = story.views else {
            return XCTFail("Expected a story with views")
        }
        XCTAssertEqual(story.sentPaidReactionCount, 5)
        XCTAssertEqual(parsedViews.topReactors?.count, 1)
        XCTAssertEqual(parsedViews.paidUnlocksCount, 4)
    }

    func testLayer236StoryViewReadsWithTheLayer240Constructor() throws {
        let raw = self.bytes("c5 ea bd b0 00 00 00 00 05 00 00 00 00 00 00 00 64 00 00 00")
        let parsed = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.StoryView)
        guard case let .storyView(view) = parsed else {
            return XCTFail("Expected a story view")
        }
        XCTAssertEqual(view.userId, 5)
        XCTAssertNil(view.paidReactionCount)
        tlWritesLayer236ConstructorIds = true
        XCTAssertEqual(self.boxed { parsed.serialize($0, true) }, raw)
    }

    /// Layer 240 wraps a transaction's paid media and 236 lists it bare, so each has a constructor of its own.
    func testStarsTransactionsOfBothLayersRead() throws {
        // flags (extended media), id "a", starsAmount 1, date 100, starsTransactionPeerAppStore
        let fields = "00 02 00 00 01 61 00 00 a3 b4 b6 bb 01 00 00 00 00 00 00 00 00 00 00 00 64 00 00 00 75 b3 57 b4 15 c4 b5 1c 01 00 00 00"
        let old = try XCTUnwrap(Api.parse(Buffer(data: self.bytes("b0 9e 65 13 " + fields + " 20 63 ed 3d"))) as? Api.StarsTransaction)
        guard case let .starsTransactionLayer236(oldData) = old else {
            return XCTFail("Expected layer 236's transaction")
        }
        XCTAssertEqual(oldData.extendedMedia?.count, 1)

        let new = try XCTUnwrap(Api.parse(Buffer(data: self.bytes("f7 50 2c 41 " + fields + " 64 9c 47 ee 20 63 ed 3d"))) as? Api.StarsTransaction)
        guard case let .starsTransaction(newData) = new else {
            return XCTFail("Expected layer 240's transaction")
        }
        XCTAssertEqual(newData.extendedMedia?.count, 1)
        XCTAssertNil(newData.storyId)
    }

    func testLayer236WritesTheIdsOfWhatLayer240Extended() {
        let settings: Api.CodeSettings = .codeSettings(.init(flags: 0, logoutTokens: nil, token: nil, appSandbox: nil, simStatus: nil))
        let ids: () -> [UInt32] = {
            return [
                self.constructorId(self.boxed { settings.serialize($0, true) }),
                self.constructorId(Api.functions.payments.getSavedStarGifts(flags: 0, giftIds: nil, attributes: nil, peer: .inputPeerSelf, collectionId: nil, offset: "", limit: 24).1.makeData()),
                self.constructorId(Api.functions.stories.activateStealthMode(flags: 3, allowPaidStars: nil, randomId: nil).1.makeData())
            ]
        }
        XCTAssertEqual(ids(), [0xf1313709, 0xd3f89908, 0xf56bc5d3])
        tlWritesLayer236ConstructorIds = true
        XCTAssertEqual(ids(), [0xad253d78, 0xa319e569, 0x57bbd166])
    }

    /// The "on sale" filter's bit 12 is `attributes` in layer 240's method, so it goes out under 236's id on both.
    func testSavedGiftsOnSaleKeepTheLayer236Method() {
        let (_, request, _) = Api.functions.payments.getSavedStarGiftsLayer236(flags: 1 << 12, peer: .inputPeerSelf, collectionId: nil, offset: "", limit: 24)
        XCTAssertEqual(request.makeData(), self.bytes("69 e5 19 a3 00 10 00 00 c9 7e a0 7d 00 00 00 00 18 00 00 00"))
    }

    func testLayer236FeedAnswersRead() throws {
        let notModified = try XCTUnwrap(Api.parse(Buffer(data: self.bytes("03 35 1a db"))) as? Api.feed.FeedMessages)
        guard case .feedMessagesNotModifiedLayer236 = notModified else {
            return XCTFail("Expected layer 236's not-modified answer")
        }
        let empty = "15 c4 b5 1c 00 00 00 00"
        let page = try XCTUnwrap(Api.parse(Buffer(data: self.bytes("b9 54 f7 dc 00 00 00 00 " + empty + " " + empty + " " + empty))) as? Api.feed.FeedMessages)
        guard case let .feedMessagesLayer236(data) = page else {
            return XCTFail("Expected layer 236's page")
        }
        XCTAssertTrue(data.messages.isEmpty)
        XCTAssertNil(data.maxPosition)
    }
}
