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
