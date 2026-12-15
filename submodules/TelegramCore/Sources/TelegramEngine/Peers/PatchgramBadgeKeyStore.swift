import CryptoKit
import Foundation

/// One badge key: the 32 bytes of Argon2id output that name a peer in the public badge feed.
struct PatchgramBadgeKey: Equatable {
    private let words: SIMD4<UInt64>

    /// From the feed's spelling: 64 lowercase hexadecimal characters.
    init?(hex: String) {
        guard hex.utf8.count == 64 else {
            return nil
        }
        var words = SIMD4<UInt64>()
        var index = 0
        for character in hex.utf8 {
            let digit: UInt8
            switch character {
            case 48 ... 57:
                digit = character - 48
            case 97 ... 102:
                digit = character - 97 + 10
            default:
                return nil
            }
            words[index / 16] = words[index / 16] << 4 | UInt64(digit)
            index += 1
        }
        self.words = words
    }

    var hex: String {
        var characters = [UInt8](repeating: 0, count: 64)
        for index in 0 ..< 64 {
            let digit = UInt8(truncatingIfNeeded: self.words[index / 16] >> UInt64(60 - (index % 16) * 4)) & 0xF
            characters[index] = digit < 10 ? 48 + digit : 97 + digit - 10
        }
        return String(decoding: characters, as: UTF8.self)
    }

    fileprivate func append(to data: inout Data) {
        for index in 0 ..< 4 {
            withUnsafeBytes(of: self.words[index].bigEndian) { data.append(contentsOf: $0) }
        }
    }

    fileprivate init(bytes: UnsafeRawBufferPointer, offset: Int) {
        var words = SIMD4<UInt64>()
        for index in 0 ..< 4 {
            words[index] = UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: offset + index * 8, as: UInt64.self))
        }
        self.words = words
    }
}

/// The badge keys of an account's own peers, kept in its Postbox so that a launch derives only the new ones: a key takes
/// Argon2id over 8 MiB, and an account has thousands of peers.
///
/// A key depends on the peer's id and the feed's derivation parameters only. The stored form names the parameters it was
/// made with, and anything that does not match them, is damaged or is larger than a store can be reads as nothing.
struct PatchgramBadgeKeyStore {
    static let maximumCount = 100_000
    private static let magic = Data("PBK1".utf8)
    private static let recordSize = 40
    private static let maximumTagLength = 512
    static let maximumDataSize = 4 + 2 + maximumTagLength + maximumCount * recordSize + 32

    /// The derivation the keys were made with (`PatchgramPublicBadgeFeed.Derivation.keyTag`).
    let derivation: String
    private(set) var keys: [Int64: PatchgramBadgeKey] = [:]

    init(derivation: String) {
        self.derivation = derivation
    }

    /// Nil unless `data` is an intact store of keys made with `derivation`.
    /// [magic][tag length: 2][tag][records: id 8, key 32][SHA-256 of everything before it]
    init?(data: Data, derivation: String) {
        let tag = Data(derivation.utf8)
        let headerSize = Self.magic.count + 2 + tag.count
        guard tag.count <= Self.maximumTagLength, data.count >= headerSize + 32, data.count <= Self.maximumDataSize, (data.count - headerSize - 32) % Self.recordSize == 0 else {
            return nil
        }
        let data = Data(data)
        let payloadSize = data.count - 32
        guard data.prefix(headerSize) == Self.header(tag: tag), Data(SHA256.hash(data: data.prefix(payloadSize))) == data.suffix(32) else {
            return nil
        }
        self.derivation = derivation
        let count = (payloadSize - headerSize) / Self.recordSize
        self.keys.reserveCapacity(count)
        data.withUnsafeBytes { bytes in
            for index in 0 ..< count {
                let offset = headerSize + index * Self.recordSize
                let id = Int64(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int64.self))
                self.keys[id] = PatchgramBadgeKey(bytes: bytes, offset: offset + 8)
            }
        }
    }

    func encoded() -> Data {
        var data = Self.header(tag: Data(self.derivation.utf8))
        data.reserveCapacity(data.count + self.keys.count * Self.recordSize + 32)
        for (id, key) in self.keys {
            withUnsafeBytes(of: id.bigEndian) { data.append(contentsOf: $0) }
            key.append(to: &data)
        }
        data.append(contentsOf: SHA256.hash(data: data))
        return data
    }

    /// Returns whether the store changed. A full store takes no more: those keys are derived again by the next launch.
    mutating func insert(_ key: PatchgramBadgeKey, id: Int64) -> Bool {
        if let current = self.keys[id] {
            guard current != key else {
                return false
            }
        } else if self.keys.count >= Self.maximumCount {
            return false
        }
        self.keys[id] = key
        return true
    }

    private static func header(tag: Data) -> Data {
        var data = Self.magic
        withUnsafeBytes(of: UInt16(clamping: tag.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(tag)
        return data
    }
}

/// Keys already derived or loaded in this process, so that accounts with the same contacts share the work. It is only
/// ever looked into by id: what an account stores comes from its own peers. Used on the badge feed's serial queue only.
final class PatchgramBadgeKeyMemo {
    /// Two derivations at most: while the salt rotates, accounts can be on the old and the new one for a moment.
    private static let maximumDerivations = 2
    private var tables: [PatchgramBadgeKeyStore] = []

    func key(id: Int64, derivation: String) -> PatchgramBadgeKey? {
        return self.tables.first(where: { $0.derivation == derivation })?.keys[id]
    }

    func insert(_ key: PatchgramBadgeKey, id: Int64, derivation: String) {
        if let index = self.tables.firstIndex(where: { $0.derivation == derivation }) {
            let _ = self.tables[index].insert(key, id: id)
            return
        }
        if self.tables.count >= Self.maximumDerivations {
            self.tables.removeFirst()
        }
        var table = PatchgramBadgeKeyStore(derivation: derivation)
        let _ = table.insert(key, id: id)
        self.tables.append(table)
    }

    func remove<S: Sequence>(ids: S) where S.Element == Int64 {
        for id in ids {
            for index in self.tables.indices {
                self.tables[index].remove(id: id)
            }
        }
    }
}

private extension PatchgramBadgeKeyStore {
    mutating func remove(id: Int64) {
        self.keys.removeValue(forKey: id)
    }
}
