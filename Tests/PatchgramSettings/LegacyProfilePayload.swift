// Frozen v1 payload decoder from fa1154bf, before optional Appearance support.
import Foundation
public struct LegacyProfilePayload: Codable, Equatable {
    public var version: Int32
    public var bools: [String: Bool]
    public var ints: [String: Int32]
    public var nullableInts: [String: PatchgramProfileNullableInt]
    public var strings: [String: String]
    public var stringArrays: [String: [String]]
    public var intArrays: [String: [Int32]]

    public init(
        version: Int32 = PatchgramSettingsProfile.payloadVersion,
        bools: [String: Bool] = [:],
        ints: [String: Int32] = [:],
        nullableInts: [String: PatchgramProfileNullableInt] = [:],
        strings: [String: String] = [:],
        stringArrays: [String: [String]] = [:],
        intArrays: [String: [Int32]] = [:]
    ) {
        self.version = version
        self.bools = bools
        self.ints = ints
        self.nullableInts = nullableInts
        self.strings = strings
        self.stringArrays = stringArrays
        self.intArrays = intArrays
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int32.self, forKey: .version) ?? PatchgramSettingsProfile.payloadVersion
        self.bools = try container.decodeIfPresent([String: Bool].self, forKey: .bools) ?? [:]
        self.ints = try container.decodeIfPresent([String: Int32].self, forKey: .ints) ?? [:]
        self.nullableInts = try container.decodeIfPresent([String: PatchgramProfileNullableInt].self, forKey: .nullableInts) ?? [:]
        self.strings = try container.decodeIfPresent([String: String].self, forKey: .strings) ?? [:]
        self.stringArrays = try container.decodeIfPresent([String: [String]].self, forKey: .stringArrays) ?? [:]
        self.intArrays = try container.decodeIfPresent([String: [Int32]].self, forKey: .intArrays) ?? [:]
    }

    public var isEmpty: Bool {
        return self.bools.isEmpty && self.ints.isEmpty && self.nullableInts.isEmpty && self.strings.isEmpty && self.stringArrays.isEmpty && self.intArrays.isEmpty
    }

    public var count: Int {
        return self.bools.count + self.ints.count + self.nullableInts.count + self.strings.count + self.stringArrays.count + self.intArrays.count
    }

    public func value(forKey key: String) -> PatchgramProfileValue? {
        if let value = self.bools[key] {
            return .bool(value)
        }
        if let value = self.ints[key] {
            return .int(value)
        }
        if let value = self.nullableInts[key] {
            return .optionalInt(value.value)
        }
        if let value = self.strings[key] {
            return .string(value)
        }
        if let value = self.stringArrays[key] {
            return .stringArray(value)
        }
        if let value = self.intArrays[key] {
            return .intArray(value)
        }
        return nil
    }

    public mutating func setValue(_ value: PatchgramProfileValue, forKey key: String) {
        switch value {
        case let .bool(value):
            self.bools[key] = value
        case let .int(value):
            self.ints[key] = value
        case let .optionalInt(value):
            self.nullableInts[key] = PatchgramProfileNullableInt(value)
        case let .string(value):
            self.strings[key] = value
        case let .stringArray(value):
            self.stringArrays[key] = value
        case let .intArray(value):
            self.intArrays[key] = value
        }
    }

    /// Captures the registered fields out of the given settings.
    public static func capture(from settings: PatchgramSettings) -> LegacyProfilePayload {
        var payload = LegacyProfilePayload()
        for field in PatchgramSettingsProfile.fields {
            payload.setValue(field.read(settings), forKey: field.key)
        }
        return payload
    }

    /// Drops everything that must not leave the device, for publishing.
    public func shareable() -> LegacyProfilePayload {
        return self.filtered(where: { $0.isShareable })
    }

    /// Drops unknown keys, type mismatches and out-of-range values. Applied to anything that came
    /// from outside this install before it is stored or shown.
    public func sanitizedForImport() -> LegacyProfilePayload {
        var result = LegacyProfilePayload(version: PatchgramSettingsProfile.payloadVersion)
        for (key, value) in self.allValues() {
            // Older profiles allowed an empty type mask. Keep them importable with all types selected.
            let value = key == "recentChatsTypes" && value == .int(0) ? PatchgramProfileValue.int(31) : value
            guard let field = PatchgramSettingsProfile.fieldsByKey[key], field.isShareable,
                  let validated = field.validated(value) else {
                continue
            }
            result.setValue(validated, forKey: key)
        }
        return result
    }

    public func applied(to settings: PatchgramSettings) -> PatchgramSettings {
        var result = settings
        for (key, value) in self.allValues() {
            guard let field = PatchgramSettingsProfile.fieldsByKey[key] else {
                continue
            }
            // A profile writes settings without passing the screens that hide the paid switches, so
            // the check has to happen here as well: without it, importing somebody's profile — or
            // reapplying one's own after premium lapsed — would be a way around the paywall.
            guard field.isAvailable else {
                continue
            }
            field.apply(value, to: &result)
        }
        // Older profiles encoded effective category flags without a master switch.
        let categoryKeys = ["disablePaidVisualsPremium", "disablePaidVisualsBusiness", "disablePaidVisualsStars", "disablePaidVisualsGifts", "disablePaidVisualsRating", "hideCustomVerification"]
        if self.value(forKey: "disableAllPaidVisuals") == nil && categoryKeys.contains(where: { self.value(forKey: $0) != nil }) {
            result.disableAllPaidVisuals = result.paidVisualsSelection != 0
        }
        result.normalizePaidVisuals()
        return result
    }

    /// The fields whose value differs from the given settings, in registry order — what the confirm
    /// step shows before anything is written.
    public func changes(against settings: PatchgramSettings) -> [PatchgramProfileChange] {
        var result: [PatchgramProfileChange] = []
        for field in PatchgramSettingsProfile.fields {
            // Same rule as `applied(to:)`: a change that will not be written is not shown as one.
            guard field.isAvailable else {
                continue
            }
            guard let value = self.value(forKey: field.key), let validated = field.validated(value) else {
                continue
            }
            let current = field.read(settings)
            if current != validated {
                result.append(PatchgramProfileChange(field: field, currentValue: current, newValue: validated))
            }
        }
        return result
    }

    private func filtered(where predicate: (PatchgramProfileField) -> Bool) -> LegacyProfilePayload {
        var result = LegacyProfilePayload(version: self.version)
        for (key, value) in self.allValues() {
            guard let field = PatchgramSettingsProfile.fieldsByKey[key], predicate(field) else {
                continue
            }
            result.setValue(value, forKey: key)
        }
        return result
    }

    private func allValues() -> [(String, PatchgramProfileValue)] {
        var result: [(String, PatchgramProfileValue)] = []
        for (key, value) in self.bools {
            result.append((key, .bool(value)))
        }
        for (key, value) in self.ints {
            result.append((key, .int(value)))
        }
        for (key, value) in self.nullableInts {
            result.append((key, .optionalInt(value.value)))
        }
        for (key, value) in self.strings {
            result.append((key, .string(value)))
        }
        for (key, value) in self.stringArrays {
            result.append((key, .stringArray(value)))
        }
        for (key, value) in self.intArrays {
            result.append((key, .intArray(value)))
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case bools
        case ints
        case nullableInts
        case strings
        case stringArrays
        case intArrays
    }
}
