import Foundation

// Boundary declarations checked against TelegramUIPreferences/PresentationThemeSettings.swift
// and TelegramCore/SyncCore/SyncCore_TelegramWallpaper.swift. UIKit/Postbox/resource IO are absent.
public enum PresentationBuiltinThemeReference: Int32, Codable { case dayClassic = 0, night = 1, day = 2, nightAccent = 3 }
public enum TelegramBaseTheme: Int32, Codable { case classic = 0, day = 1, night = 2, tinted = 3 }
public enum PresentationFontSize: Int32, Codable { case extraSmall = 0, small, regular, large, extraLarge, extraLargeX2, medium }
public enum PresentationThemeBaseColor: Int32, Codable { case blue, cyan, green, pink, orange, purple, red, yellow, gray, black, white, custom, preset, theme }

public struct WallpaperSettings: Codable, Equatable {
    public var blur: Bool = false
    public var motion: Bool = false
    public var colors: [UInt32] = []
    public var intensity: Int32?
    public var rotation: Int32?
    public var emoticon: String?
}
public enum TelegramWallpaper: Codable, Equatable {
    public struct Gradient: Codable, Equatable { public var id: Int64?; public var colors: [UInt32]; public var settings: WallpaperSettings }
    // Only resource-independent fields used by mapping are represented. The production File
    // carries IDs, hashes and TelegramMediaFile too; those deliberately never enter the DTO.
    public struct File: Codable, Equatable { public var slug: String; public var settings: WallpaperSettings }
    case builtin(WallpaperSettings)
    case color(UInt32)
    case gradient(Gradient)
    case file(File)
    case emoticon(String)
    case image([String], WallpaperSettings)
    public func withUpdatedSettings(_ settings: WallpaperSettings) -> TelegramWallpaper {
        switch self {
        case let .file(value): return .file(File(slug: value.slug, settings: settings))
        case let .gradient(value): return .gradient(Gradient(id: value.id, colors: value.colors, settings: settings))
        case .builtin: return .builtin(settings)
        case let .image(value, _): return .image(value, settings)
        default: return self
        }
    }
}
public struct TelegramTheme: Codable, Equatable { public var id: Int64; public var slug: String }
public struct PresentationCloudTheme: Codable, Equatable {
    public var theme: TelegramTheme
    public var resolvedWallpaper: TelegramWallpaper?
    public var creatorAccountId: Int64?
}
public struct PresentationLocalTheme: Codable, Equatable { public var fileId: Int64 }
public enum PresentationThemeReference: Codable, Equatable {
    case builtin(PresentationBuiltinThemeReference)
    case local(PresentationLocalTheme)
    case cloud(PresentationCloudTheme)
    // Same namespace/hash formula as the production reference's index.
    public var index: Int64 {
        func hash(_ id: Int64) -> Int64 {
            let bits = UInt64(bitPattern: id)
            let mixed = UInt32(bits >> 32) &* 20261 &+ UInt32(bits & 0xffffffff)
            return Int64(mixed & 0x7fffffff)
        }
        switch self {
        case let .builtin(value): return Int64(value.rawValue)
        case let .local(value): return (1 << 32) | hash(value.fileId)
        case let .cloud(value): return (2 << 32) | hash(value.theme.id)
        }
    }
}
public struct PresentationThemeAccentColor: Codable, Equatable {
    public var index: Int32
    public var baseColor: PresentationThemeBaseColor
    public var accentColor: UInt32?
    public var bubbleColors: [UInt32] = []
    public var wallpaper: TelegramWallpaper?
    public var themeIndex: Int64?
    // Preserve the actual native equality blind spot so the regression tests exercise the
    // mapping's additional comparison of wallpaper/themeIndex instead of hiding the bug.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index && lhs.baseColor == rhs.baseColor && lhs.accentColor == rhs.accentColor && lhs.bubbleColors == rhs.bubbleColors
    }
}
public func coloredThemeIndex(reference: PresentationThemeReference, accentColor: PresentationThemeAccentColor?) -> Int64 {
    guard let accentColor else { return reference.index }
    if case .builtin = reference { return reference.index * 1000 &+ Int64(accentColor.index) }
    return reference.index &+ Int64(accentColor.index)
}
public enum AutomaticThemeSwitchTimeBasedSetting: Codable, Equatable {
    case manual(fromSeconds: Int32, toSeconds: Int32)
    case automatic(latitude: Double, longitude: Double, localizedName: String)
}
public enum AutomaticThemeSwitchTrigger: Codable, Equatable {
    case system, explicitNone
    case brightness(threshold: Double)
    case timeBased(setting: AutomaticThemeSwitchTimeBasedSetting)
}
public struct AutomaticThemeSwitchSetting: Codable, Equatable {
    public var force: Bool
    public var trigger: AutomaticThemeSwitchTrigger
    public var theme: PresentationThemeReference
}
public struct PresentationChatBubbleSettings: Codable, Equatable {
    public var mainRadius: Int32
    public var auxiliaryRadius: Int32
    public var mergeBubbleCorners: Bool
}
public struct PresentationThemeSettings: Codable, Equatable {
    public var nativeRawValue = NativeAppearanceRawValue(value: "theme-object")
    public var theme: PresentationThemeReference = .builtin(.dayClassic)
    public var themePreferredBaseTheme: [Int64: TelegramBaseTheme] = [:]
    public var themeSpecificAccentColors: [Int64: PresentationThemeAccentColor] = [:]
    public var themeSpecificChatWallpapers: [Int64: TelegramWallpaper] = [:]
    public var useSystemFont: Bool = true
    public var fontSize: PresentationFontSize = .regular
    public var listsFontSize: PresentationFontSize = .regular
    public var chatBubbleSettings = PresentationChatBubbleSettings(mainRadius: 16, auxiliaryRadius: 8, mergeBubbleCorners: true)
    public var automaticThemeSwitchSetting = AutomaticThemeSwitchSetting(force: false, trigger: .system, theme: .builtin(.night))
    public var largeEmoji: Bool = true
    public var reduceMotion: Bool = false
    public static var defaultSettings: Self { Self() }
}

// Actual profile payload filtering/import boundaries are tested by PatchgramSettingsProfiles.
// These two declarations expose just the data required to compile the real mapping extension.
public struct PatchgramSettings {}
public struct PatchgramProfilePayload {
    public var appearance: PatchgramProfileAppearance?
    public var localAppearance: Data?
    public static func capture(from settings: PatchgramSettings, accountId: Int64? = nil) -> Self { Self() }
}

// Instrument the actual production Postbox codecs so the mapping test checks the boundary too.
var nativeAppearanceEncodeCalls = 0
var nativeAppearanceDecodeCalls = 0
public final class EngineAdaptedPostboxEncoder {
    public init() {}
    public func encode<T: Encodable>(_ value: T) throws -> Data {
        nativeAppearanceEncodeCalls += 1
        return try AdaptedPostboxEncoder().encode(value)
    }
}
public final class EngineAdaptedPostboxDecoder {
    public init() {}
    public func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        nativeAppearanceDecodeCalls += 1
        return try AdaptedPostboxDecoder().decode(type, from: data)
    }
}

// Reproduce the native theme-settings boundary that traps under JSON. This uses the
// real RawObjectData special cases in the production Postbox encoder and decoder.
public struct NativeAppearanceRawValue: Codable, Equatable {
    public let value: String
    enum CodingKeys: String, CodingKey { case raw }
    public init(value: String) { self.value = value }
    public func encode(to encoder: Encoder) throws {
        let object = PostboxEncoder()
        object.encodeString(value, forKey: "value")
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(AdaptedPostboxEncoder.RawObjectData(typeHash: 42, data: object.makeData()), forKey: .raw)
    }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(AdaptedPostboxDecoder.RawObjectData.self, forKey: .raw)
        self.value = PostboxDecoder(buffer: MemoryBuffer(data: raw.data)).decodeStringForKey("value", orElse: "")
    }
}
func postboxLog(_ message: @autoclosure () -> String) {}
func mdb_cmp_memn(_ a: UnsafeMutableRawPointer, _ aLength: Int, _ b: UnsafeMutableRawPointer, _ bLength: Int) -> Int {
    let result = memcmp(a, b, min(aLength, bLength))
    return result == 0 ? aLength - bLength : Int(result)
}

// Other fixture fields use a data blob because their synthesized Swift enum coding is
// not the production theme coding. The separate raw object still uses real Postbox wire IO.
private struct NativeAppearanceFixtureFields: Codable {
    public var theme: PresentationThemeReference = .builtin(.dayClassic)
    public var themePreferredBaseTheme: [Int64: TelegramBaseTheme] = [:]
    public var themeSpecificAccentColors: [Int64: PresentationThemeAccentColor] = [:]
    public var themeSpecificChatWallpapers: [Int64: TelegramWallpaper] = [:]
    public var useSystemFont: Bool = true
    public var fontSize: PresentationFontSize = .regular
    public var listsFontSize: PresentationFontSize = .regular
    public var chatBubbleSettings = PresentationChatBubbleSettings(mainRadius: 16, auxiliaryRadius: 8, mergeBubbleCorners: true)
    public var automaticThemeSwitchSetting = AutomaticThemeSwitchSetting(force: false, trigger: .system, theme: .builtin(.night))
    public var largeEmoji: Bool = true
    public var reduceMotion: Bool = false
}
extension PresentationThemeSettings {
    private enum NativeCodingKeys: String, CodingKey { case raw, fields }
    public func encode(to encoder: Encoder) throws {
        var fields = NativeAppearanceFixtureFields()
        fields.theme = self.theme
        fields.themePreferredBaseTheme = self.themePreferredBaseTheme
        fields.themeSpecificAccentColors = self.themeSpecificAccentColors
        fields.themeSpecificChatWallpapers = self.themeSpecificChatWallpapers
        fields.useSystemFont = self.useSystemFont
        fields.fontSize = self.fontSize
        fields.listsFontSize = self.listsFontSize
        fields.chatBubbleSettings = self.chatBubbleSettings
        fields.automaticThemeSwitchSetting = self.automaticThemeSwitchSetting
        fields.largeEmoji = self.largeEmoji
        fields.reduceMotion = self.reduceMotion
        var container = encoder.container(keyedBy: NativeCodingKeys.self)
        try container.encode(self.nativeRawValue, forKey: .raw)
        try container.encode(JSONEncoder().encode(fields), forKey: .fields)
    }
    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: NativeCodingKeys.self)
        self.nativeRawValue = try container.decode(NativeAppearanceRawValue.self, forKey: .raw)
        let fields = try JSONDecoder().decode(NativeAppearanceFixtureFields.self, from: container.decode(Data.self, forKey: .fields))
        self.theme = fields.theme
        self.themePreferredBaseTheme = fields.themePreferredBaseTheme
        self.themeSpecificAccentColors = fields.themeSpecificAccentColors
        self.themeSpecificChatWallpapers = fields.themeSpecificChatWallpapers
        self.useSystemFont = fields.useSystemFont
        self.fontSize = fields.fontSize
        self.listsFontSize = fields.listsFontSize
        self.chatBubbleSettings = fields.chatBubbleSettings
        self.automaticThemeSwitchSetting = fields.automaticThemeSwitchSetting
        self.largeEmoji = fields.largeEmoji
        self.reduceMotion = fields.reduceMotion
    }
}
