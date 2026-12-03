import Foundation

/// Identifies the client whose JPEG encoder produced a file, from the first bytes of that file.
///
/// These are not client stamps. They are ordinary JPEG header fields — the JFIF density values, the
/// presence and length of an embedded ICC profile, and the start of the quantisation tables — which
/// happen to differ between encoders and the qualities they are asked for. So a match names the
/// encoder that wrote the file and nothing more: it is a hint about the sending client, not
/// something the server vouches for, and every byte of it can be produced deliberately.
public struct PatchgramMediaOriginSignature {
    public let prefix: [UInt8]
    /// `nil` for a signature that is recognised but identifies nobody — see the catch-all entry.
    public let client: String?

    public init(prefix: [UInt8], client: String?) {
        self.prefix = prefix
        self.client = client
    }
}

public enum PatchgramMediaOrigin {
    /// Bytes needed to decide the encoder signatures, whose longest entries run to 46 bytes.
    public static let requiredPrefixLength = 64

    /// Bounded header read for custom comments as well as encoder signatures. A 60-byte comment
    /// after JFIF already needs 84 bytes; leave room for other metadata preceding that comment.
    public static let requiredCommentPrefixLength = 4096

    /// Legacy custom-text limit, in UTF-8 bytes, for previously sent media.
    public static let maximumCommentLength = 60

    /// No entry is a prefix of another — the tests pin it. A file therefore matches at most one
    /// entry, and the lookup needs neither an order nor a longest-match rule.
    ///
    /// Several entries deliberately share the label `Desktop`: the differences between the desktop
    /// builds are real but were not worth reporting.
    ///
    /// One entry has no label at all. `units 1, 72 dpi, no ICC` is the plainest JFIF header there
    /// is, written by desktop Linux, by Unigram, and by encoders that have nothing to do with
    /// either — Android's video-cover path among them, which is how a video sent from Android came
    /// to be reported as a desktop. It matches, and identifies nobody, and saying so is the only
    /// honest answer the bytes support.
    public static let signatures: [PatchgramMediaOriginSignature] = [
        signature("FFD8FFE000104A46494600010100000100010000FFDB004300090607", "iOS"),
        signature("FFD8FFE000104A46494600010101004800480000FFE201D84943435F50524F46494C45", "Android"),
        signature("FFD8FFE000104A464946000101010078", "Desktop"),
        signature("FFD8FFE000104A464946000101010060", "Desktop"),
        signature("FFD8FFE000104A46494600010101004800480000FFE201DB", "Desktop"),
        signature("FFD8FFE000104A46494600010101004800480000FFDB00", nil),
        signature("FFD8FFE000104A46494600010101004800480000FFE202284943435F50524F46494C450001010000021800000000", "Android, old"),
        signature("FFD8FFE000104A4649460001010101", "Desktop"),
        signature("FFD8FFE000104A46494600010101009000900000FFE201DB", "Desktop"),
        signature("FFD8FFE000104A46494600010100000100010000FFDB004300090606", "macOS"),
        signature("FFD8FFE000104A46494600010100000100010000FFDB004300080606", "macOS, 2"),
        signature("FFD8FFE000104A46494600010101009000900000FFDB004300", "macOS, 3"),
        signature("FFD8FFE000104A46494600010101004800480000FFE201F04943435F50524F46494C45", "Desktop"),
        signature("FFD8FFE000104A46494600010101004800480000FFE202284943435F50524F46494C45000101000002186170706C", "iOS, Share menu"),
        signature("FFD8FFE000104A46494600010101004800480000FFE202184943435F50524F46494C45", "Android, 2"),
        signature("FFD8FFE000104A46494600010101004800480000FFE202404943435F50524F46494C45", "Android, 3"),
        signature("FFD8FFE000104A46494600010100004800480000FFC000110801", "iOS, 2")
    ]

    public enum Match {
        /// The prefix matched an entry that names a client.
        case client(String)
        /// Enough bytes were read and none matched. Kept distinct from `undetermined` because
        /// "looked and did not recognise" is information — it is how a new client, or a forged
        /// header, announces itself.
        case unrecognized
        /// Not enough bytes, or not a JPEG at all. No claim is made.
        case undetermined
    }

    public static func match(prefix data: Data) -> Match {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            return .undetermined
        }
        for signature in self.signatures where bytes.count >= signature.prefix.count {
            if Array(bytes[0 ..< signature.prefix.count]) == signature.prefix {
                // A matched entry with no client is the catch-all: recognised, identifies nobody,
                // and therefore the same answer as no match at all.
                guard let client = signature.client else {
                    return .unrecognized
                }
                return .client(client)
            }
        }
        if bytes.count < self.requiredPrefixLength {
            return .undetermined
        }
        return .unrecognized
    }

    /// Historical custom-text signature, retained only for reading and testing older media.
    public static let customMarkerDensity: UInt16 = 200
    public static let customMarkerDensityUnit: UInt8 = 1

    /// Reads a complete, printable UTF-8 comment written by custom-marker mode. The existing wire
    /// format is a plain JPEG COM segment, with no prefix or envelope. Never display a partial
    /// comment or scan entropy-coded image data; both input work and the displayed text are bounded.
    public static func comment(prefix data: Data) -> String? {
        let bytes = Array(data.prefix(self.requiredCommentPrefixLength))
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            return nil
        }
        var index = 2
        while index < bytes.count {
            guard bytes[index] == 0xFF else {
                return nil
            }
            // JPEG permits repeated 0xFF fill bytes before a marker code.
            while index < bytes.count && bytes[index] == 0xFF {
                index += 1
            }
            guard index < bytes.count else {
                return nil
            }
            let marker = bytes[index]
            index += 1
            // Scan/image boundaries and standalone markers have no segment length to walk.
            guard marker != 0x00, marker != 0x01, !(0xD0 ... 0xDA).contains(marker), index + 2 <= bytes.count else {
                return nil
            }
            let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            guard length >= 2, length <= bytes.count - index else {
                return nil
            }
            let end = index + length
            if marker == 0xFE {
                let start = index + 2
                guard start < end, end - start <= self.maximumCommentLength,
                    let text = String(bytes: bytes[start ..< end], encoding: .utf8),
                    !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
                return text
            }
            index = end
        }
        return nil
    }

    private static func signature(_ hex: String, _ client: String?) -> PatchgramMediaOriginSignature {
        // The force-unwrap is deliberate: this table is a constant in this file, and a typo in it is
        // a programming error that should stop the tests at once rather than degrade into a
        // signature that silently never matches.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index ..< next], radix: 16)!)
            index = next
        }
        return PatchgramMediaOriginSignature(prefix: bytes, client: client)
    }
}

/// What to write into an outgoing JPEG's header so that a reader of the table above names a given
/// client.
///
/// These live beside the signatures on purpose: the prefixes and the parameters are two views of one
/// fact, and in two modules they drift. `expectedPrefix` is what makes that testable — the header
/// these parameters imply, fed back through `match` in the tests.
public struct PatchgramMediaOriginTarget {
    public let id: String
    public let client: String
    public let densityUnit: UInt8
    public let xDensity: UInt16
    public let yDensity: UInt16
    /// The profile itself, without the segment header the encoder wraps around it.
    public let iccProfile: [UInt8]?

    public init(id: String, client: String, densityUnit: UInt8, xDensity: UInt16, yDensity: UInt16, iccProfile: [UInt8]?) {
        self.id = id
        self.client = client
        self.densityUnit = densityUnit
        self.xDensity = xDensity
        self.yDensity = yDensity
        self.iccProfile = iccProfile
    }

    /// The body of the APP2 segment: the identifier, the two chunk counters, and the profile. The
    /// encoder writes this verbatim after the marker, so the declared segment length works out to
    /// the profile's size plus sixteen — which is what the table's ICC entries encode.
    public var iccSegmentBody: [UInt8]? {
        guard let iccProfile = self.iccProfile else {
            return nil
        }
        var bytes = Array("ICC_PROFILE".utf8)
        bytes.append(0x00)
        bytes.append(contentsOf: [0x01, 0x01])
        bytes.append(contentsOf: iccProfile)
        return bytes
    }

    /// The header these parameters produce, as far as the table ever looks.
    public var expectedPrefix: [UInt8] {
        var bytes: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]
        bytes.append(contentsOf: Array("JFIF".utf8))
        bytes.append(0x00)
        bytes.append(contentsOf: [0x01, 0x01, self.densityUnit])
        bytes.append(contentsOf: [UInt8(self.xDensity >> 8), UInt8(self.xDensity & 0xFF)])
        bytes.append(contentsOf: [UInt8(self.yDensity >> 8), UInt8(self.yDensity & 0xFF)])
        bytes.append(contentsOf: [0x00, 0x00])
        if let body = self.iccSegmentBody {
            let segmentLength = body.count + 2
            bytes.append(contentsOf: [0xFF, 0xE2, UInt8(segmentLength >> 8), UInt8(segmentLength & 0xFF)])
            bytes.append(contentsOf: Array("ICC_PROFILE".utf8))
        } else {
            // With no profile the next marker is the quantisation table, whose length this encoder
            // writes as 0x0043 — so the byte after the marker is 0x00, which is where the table's
            // shortest desktop entry ends.
            bytes.append(contentsOf: [0xFF, 0xDB, 0x00])
        }
        return bytes
    }
}

public extension PatchgramMediaOrigin {
    /// Only targets reachable with encoder settings and an embedded profile. `macOS` is absent
    /// because its rows reach into the quantisation tables, which would need another encoder's
    /// tables rather than another quality number — and a target that half-matched would be a picker
    /// that lies about what it did.
    static var targets: [PatchgramMediaOriginTarget] {
        var result: [PatchgramMediaOriginTarget] = [
            // 120 dpi rather than 72: at 72 with no profile this is the entry that identifies
            // nobody, so the choice would read back as unknown.
            PatchgramMediaOriginTarget(id: "desktop", client: "Desktop", densityUnit: 1, xDensity: 120, yDensity: 120, iccProfile: nil)
        ]
        if let androidProfile = PatchgramMediaOriginProfiles.android {
            result.append(PatchgramMediaOriginTarget(id: "android", client: "Android", densityUnit: 1, xDensity: 72, yDensity: 72, iccProfile: androidProfile))
        }
        return result
    }

    static func target(id: String) -> PatchgramMediaOriginTarget? {
        return self.targets.first(where: { $0.id == id })
    }
}
