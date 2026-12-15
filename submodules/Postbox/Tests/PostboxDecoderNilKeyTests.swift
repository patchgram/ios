import Foundation
import XCTest
@testable import Postbox

private struct Inner: Codable, Equatable {
    var text: String?
    var number: Int32?
}

private struct Outer: Codable, Equatable {
    var first: Int32?
    var inner: Inner?
    var items: [Inner]?
    var blob: Data?
    var last: String?
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state = self.state &+ 0x9E37_79B9_7F4A_7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// `decodeNilForKey` answers from the key's own entry. It used to skip a present value and scan on to the end of the
/// buffer looking for a Nil entry of the same key, so every present value read through `decodeIfPresent` cost a pass
/// over the whole object.
final class PostboxDecoderNilKeyTests: XCTestCase {
    private func decoder(_ encode: (PostboxEncoder) -> Void) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        encode(encoder)
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    func testNilPresentAndAbsentKeys() {
        let decoder = self.decoder { encoder in
            encoder.encodeInt32(1, forKey: "first")
            encoder.encodeNil(forKey: "nil")
            encoder.encodeString("value", forKey: "last")
        }
        // Twice, so that the second round starts in the middle of the buffer and wraps.
        for _ in 0 ..< 2 {
            XCTAssertFalse(decoder.decodeNilForKey("first"))
            XCTAssertTrue(decoder.decodeNilForKey("nil"))
            XCTAssertFalse(decoder.decodeNilForKey("last"))
            XCTAssertFalse(decoder.decodeNilForKey("absent"))
        }
    }

    func testNilAsTheFirstAndTheLastKey() {
        let decoder = self.decoder { encoder in
            encoder.encodeNil(forKey: "a")
            encoder.encodeInt64(5, forKey: "b")
            encoder.encodeNil(forKey: "c")
        }
        XCTAssertTrue(decoder.decodeNilForKey("c"))
        XCTAssertTrue(decoder.decodeNilForKey("a"))
        XCTAssertFalse(decoder.decodeNilForKey("b"))
        XCTAssertEqual(decoder.decodeOptionalInt64ForKey("b"), 5)
        XCTAssertTrue(decoder.decodeNilForKey("c"))
        XCTAssertTrue(decoder.decodeNilForKey("c"))
    }

    func testTypedReadsAfterTheNilCheck() {
        let decoder = self.decoder { encoder in
            encoder.encodeInt32(7, forKey: "i")
            encoder.encodeString("text", forKey: "s")
            encoder.encodeBool(true, forKey: "b")
            encoder.encodeData(Data([1, 2, 3]), forKey: "d")
        }
        for key in ["b", "i", "d", "s", "i"] {
            XCTAssertFalse(decoder.decodeNilForKey(key))
            switch key {
            case "i":
                XCTAssertEqual(decoder.decodeOptionalInt32ForKey(key), 7)
            case "s":
                XCTAssertEqual(decoder.decodeOptionalStringForKey(key), "text")
            case "b":
                XCTAssertEqual(decoder.decodeOptionalBoolForKey(key), true)
            default:
                XCTAssertEqual(decoder.decodeDataForKey(key), Data([1, 2, 3]))
            }
        }
        // A value of another type is present, not nil, and a typed read of it still fails.
        XCTAssertFalse(decoder.decodeNilForKey("s"))
        XCTAssertNil(decoder.decodeOptionalInt32ForKey("s"))
        XCTAssertEqual(decoder.decodeOptionalStringForKey("s"), "text")
    }

    /// The one difference from the old scan: a value followed by a Nil of the same key reads as the value. Stored objects
    /// that repeat a key exist (`TelegramMediaInvoice` "sp", `TelegramMediaImageRepresentation` "th"), but they are read
    /// with the typed getters, which are unchanged; a `Codable` object, the only reader of `decodeNilForKey`, writes
    /// each key once.
    func testRepeatedKeyIsDecidedByItsFirstEntry() {
        let valueFirst = self.decoder { encoder in
            encoder.encodeString("start", forKey: "k")
            encoder.encodeNil(forKey: "k")
        }
        XCTAssertFalse(valueFirst.decodeNilForKey("k"))
        XCTAssertEqual(valueFirst.decodeOptionalStringForKey("k"), "start")

        let nilFirst = self.decoder { encoder in
            encoder.encodeNil(forKey: "k")
            encoder.encodeInt32(3, forKey: "k")
        }
        XCTAssertTrue(nilFirst.decodeNilForKey("k"))
        XCTAssertEqual(nilFirst.decodeOptionalInt32ForKey("k"), 3)
    }

    func testEmptyAndTruncatedBuffers() {
        let empty = PostboxDecoder(buffer: MemoryBuffer())
        XCTAssertFalse(empty.decodeNilForKey("k"))

        let encoder = PostboxEncoder()
        encoder.encodeInt32(1, forKey: "a")
        encoder.encodeNil(forKey: "n")
        encoder.encodeString("text", forKey: "s")
        let data = encoder.makeData()
        // "a" takes 1 + 1 + 1 + 4 bytes and "n" 1 + 1 + 1.
        for length in 0 ... data.count {
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data.prefix(length)))
            XCTAssertEqual(decoder.decodeNilForKey("n"), length >= 10, "\(length) bytes")
            XCTAssertFalse(decoder.decodeNilForKey("a"), "\(length) bytes")
            XCTAssertFalse(decoder.decodeNilForKey("s"), "\(length) bytes")
        }
    }

    func testOptionalFieldsOfNestedObjects() throws {
        let values = [
            Outer(first: nil, inner: nil, items: nil, blob: nil, last: nil),
            Outer(first: 1, inner: Inner(text: "a", number: nil), items: [Inner(text: nil, number: 2), Inner(text: "b", number: 3)], blob: Data([9]), last: "z"),
            Outer(first: nil, inner: Inner(text: nil, number: nil), items: [], blob: Data(), last: ""),
        ]
        for value in values {
            let data = try AdaptedPostboxEncoder().encode(value)
            XCTAssertEqual(try AdaptedPostboxDecoder().decode(Outer.self, from: data), value)
        }
    }

    /// Random objects read in random order, against what was written.
    func testRandomObjectsReadOutOfOrder() {
        var generator = SeededGenerator(state: 20261215)
        for _ in 0 ..< 500 {
            var written: [(key: String, kind: Int)] = []
            let encoder = PostboxEncoder()
            for index in 0 ..< Int.random(in: 0 ... 24, using: &generator) {
                // Keys of several lengths, some a prefix of another.
                let key = String(repeating: "k", count: index % 3) + "\(index)"
                let kind = Int.random(in: 0 ... 7, using: &generator)
                switch kind {
                case 0:
                    encoder.encodeNil(forKey: key)
                case 1:
                    encoder.encodeInt32(Int32(index), forKey: key)
                case 2:
                    encoder.encodeString(String(repeating: "v", count: index), forKey: key)
                case 3:
                    encoder.encodeInt64Array([1, 2, Int64(index)], forKey: key)
                case 4:
                    encoder.encodeStringArray(["a", "bc"], forKey: key)
                case 5:
                    encoder.encode(Inner(text: "t", number: nil), forKey: key)
                case 6:
                    encoder.encodeArray([Inner(text: nil, number: 1)], forKey: key)
                default:
                    encoder.encodeData(Data(repeating: 11, count: index), forKey: key)
                }
                written.append((key, kind))
            }
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
            for _ in 0 ..< 60 {
                guard let entry = written.randomElement(using: &generator), Int.random(in: 0 ..< 6, using: &generator) != 0 else {
                    XCTAssertFalse(decoder.decodeNilForKey("absent"))
                    continue
                }
                XCTAssertEqual(decoder.decodeNilForKey(entry.key), entry.kind == 0)
                if entry.kind == 1 {
                    XCTAssertEqual(decoder.decodeOptionalInt32ForKey(entry.key), Int32(entry.key.filter { $0 != "k" }))
                }
            }
        }
    }
}
