import Foundation

/// Portable Appearance settings. Kept outside the v1 switch registry so older clients ignore
/// this optional section without losing the settings they already understand.
public struct PatchgramProfileAppearance: Codable, Equatable {
    public struct Theme: Codable, Equatable {
        public var builtin: Int32?
        public var slug: String?
        public var isValid: Bool {
            if let builtin { return (0 ... 3).contains(builtin) && slug == nil }
            return slug.map(PatchgramProfileAppearance.validSlug) ?? false
        }
    }

    public struct Wallpaper: Codable, Equatable {
        public var kind: String
        public var colors: [UInt32]
        public var slug: String?
        public var emoticon: String?
        public var blur: Bool
        public var motion: Bool
        public var intensity: Int32?
        public var rotation: Int32?
        public var isValid: Bool {
            guard colors.count <= 4, colors.allSatisfy({ $0 <= 0xffffff }),
                  slug.map(PatchgramProfileAppearance.validSlug) ?? true,
                  emoticon.map({ !$0.isEmpty && $0.utf8.count <= 64 }) ?? true,
                  intensity.map({ (-100 ... 100).contains($0) }) ?? true,
                  rotation.map({ (0 ... 359).contains($0) }) ?? true else { return false }
            switch kind {
            case "builtin": return slug == nil && emoticon == nil
            case "color": return colors.count == 1 && slug == nil && emoticon == nil
            case "gradient": return (2 ... 4).contains(colors.count) && slug == nil && emoticon == nil
            case "file": return slug.map(PatchgramProfileAppearance.validSlug) ?? false
            case "emoticon": return emoticon.map({ !$0.isEmpty && $0.utf8.count <= 64 }) ?? false
            default: return false
            }
        }
    }

    public struct Accent: Codable, Equatable {
        public var themeIndex: String
        public var index: Int32
        public var baseColor: Int32
        public var color: UInt32?
        public var bubbleColors: [UInt32]
        public var wallpaper: Wallpaper?
        public var themeColorIndex: String?
        public var isValid: Bool {
            return themeIndex.utf8.count <= 32 && Int64(themeIndex) != nil && (0 ... 13).contains(baseColor)
                && (color.map({ $0 <= 0xffffff }) ?? true)
                && bubbleColors.count <= 4 && bubbleColors.allSatisfy({ $0 <= 0xffffff })
                && (wallpaper?.isValid ?? true)
                && (themeColorIndex.map({ $0.utf8.count <= 32 && Int64($0) != nil }) ?? true)
        }
    }

    public struct WallpaperEntry: Codable, Equatable {
        public var themeIndex: String
        public var wallpaper: Wallpaper
    }

    public struct NightMode: Codable, Equatable {
        public var mode: String
        public var force: Bool
        public var fromSeconds: Int32?
        public var toSeconds: Int32?
        public var brightness: Double?
        public var isValid: Bool {
            switch mode {
            case "system", "none": return fromSeconds == nil && toSeconds == nil && brightness == nil
            case "time":
                return fromSeconds.map({ (0 ... 86399).contains($0) }) == true
                    && toSeconds.map({ (0 ... 86399).contains($0) }) == true && brightness == nil
            case "brightness": return brightness.map({ $0.isFinite && (0 ... 1).contains($0) }) == true
                && (fromSeconds.map({ (0 ... 86399).contains($0) }) ?? true)
                && (toSeconds.map({ (0 ... 86399).contains($0) }) ?? true)
            // A solar schedule depends on this device's location; importing it preserves the
            // recipient's existing trigger instead of publishing the sender's coordinates.
            case "local": return fromSeconds == nil && toSeconds == nil && brightness == nil
            default: return false
            }
        }
    }

    public var version: Int32 = 1
    public var theme: Theme?
    public var nightTheme: Theme?
    public var resetAccentIndices: [String]?
    public var resetWallpaperIndices: [String]?
    public var resetBaseThemeIndices: [String]?
    public var preferredBaseThemes: [String: Int32]
    public var accents: [Accent]
    public var wallpapers: [WallpaperEntry]
    public var useSystemFont: Bool
    public var fontSize: Int32
    public var listsFontSize: Int32
    public var bubbleRadius: Int32
    public var auxiliaryBubbleRadius: Int32
    public var mergeBubbleCorners: Bool
    public var largeEmoji: Bool
    public var reduceMotion: Bool
    public var nightMode: NightMode

    public var isValid: Bool {
        return validIndices(resetAccentIndices) && validIndices(resetWallpaperIndices) && validIndices(resetBaseThemeIndices)
            && version == 1 && (theme?.isValid ?? true) && (nightTheme?.isValid ?? true)
            && preferredBaseThemes.count <= 32
            && preferredBaseThemes.allSatisfy({ $0.key.utf8.count <= 32 && Int64($0.key) != nil && (0 ... 3).contains($0.value) })
            && accents.count <= 32 && accents.allSatisfy({ $0.isValid })
            && Set(accents.map(\.themeIndex)).count == accents.count
            && wallpapers.count <= 32 && wallpapers.allSatisfy({ $0.themeIndex.utf8.count <= 32 && Int64($0.themeIndex) != nil && $0.wallpaper.isValid })
            && Set(wallpapers.map(\.themeIndex)).count == wallpapers.count
            && (0 ... 6).contains(fontSize) && (0 ... 6).contains(listsFontSize)
            && (0 ... 30).contains(bubbleRadius) && (0 ... 30).contains(auxiliaryBubbleRadius)
            && nightMode.isValid
    }

    private func validIndices(_ values: [String]?) -> Bool {
        guard let values else { return true }
        return values.count <= 32 && Set(values).count == values.count && values.allSatisfy { $0.utf8.count <= 32 && Int64($0) != nil }
    }

    private static func validSlug(_ value: String) -> Bool {
        return !value.isEmpty && value.utf8.count <= 128
            && value.utf8.allSatisfy { (65 ... 90).contains($0) || (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 45 || $0 == 95 }
    }
}
