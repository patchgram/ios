import Foundation
import TelegramCore
import TelegramUIPreferences

extension PatchgramProfileAppearance.Theme {
    init?(_ reference: PresentationThemeReference) {
        switch reference {
        case let .builtin(value): self.init(builtin: value.rawValue, slug: nil)
        case let .cloud(value): self.init(builtin: nil, slug: value.theme.slug)
        case .local: return nil
        }
    }

    public func resolved(themes: [String: PresentationCloudTheme]) -> PresentationThemeReference? {
        if let builtin, let value = PresentationBuiltinThemeReference(rawValue: builtin) { return .builtin(value) }
        if let slug, let theme = themes[slug] {
            return .cloud(theme)
        }
        return nil
    }
}

extension PatchgramProfileAppearance.Wallpaper {
    init?(_ wallpaper: TelegramWallpaper) {
        let settings: WallpaperSettings
        switch wallpaper {
        case let .builtin(value): self.kind = "builtin"; self.colors = value.colors; settings = value
        case let .color(value): self.kind = "color"; self.colors = [value]; settings = WallpaperSettings()
        case let .gradient(value): self.kind = "gradient"; self.colors = value.colors; settings = value.settings
        case let .file(value):
            if let emoticon = value.settings.emoticon {
                self.kind = "emoticon"; self.emoticon = emoticon
            } else {
                self.kind = "file"; self.slug = value.slug
            }
            self.colors = value.settings.colors; settings = value.settings
        case let .emoticon(value): self.kind = "emoticon"; self.emoticon = value; self.colors = []; settings = WallpaperSettings()
        case .image: return nil
        }
        self.blur = settings.blur; self.motion = settings.motion
        self.intensity = settings.intensity; self.rotation = settings.rotation
        guard self.isValid else { return nil }
    }

    public func resolved(wallpapers: [String: TelegramWallpaper]) -> TelegramWallpaper? {
        guard self.isValid else { return nil }
        let settings = WallpaperSettings(blur: blur, motion: motion, colors: colors, intensity: intensity, rotation: rotation, emoticon: emoticon)
        switch kind {
        case "builtin": return .builtin(settings)
        case "color": return colors.first.map(TelegramWallpaper.color)
        case "gradient": return .gradient(TelegramWallpaper.Gradient(id: nil, colors: colors, settings: settings))
        case "emoticon": return emoticon.map(TelegramWallpaper.emoticon)
        case "file":
            guard let slug, let value = wallpapers[slug] else { return nil }
            return value.withUpdatedSettings(settings)
        default: return nil
        }
    }
}

extension PatchgramProfileAppearance {
    public static func capture(from settings: PresentationThemeSettings) -> PatchgramProfileAppearance {
        let nightMode: NightMode
        let force = settings.automaticThemeSwitchSetting.force
        switch settings.automaticThemeSwitchSetting.trigger {
        case .system: nightMode = NightMode(mode: "system", force: force)
        case .explicitNone: nightMode = NightMode(mode: "none", force: force)
        case let .brightness(threshold): nightMode = NightMode(mode: "brightness", force: force, brightness: threshold)
        case let .timeBased(setting):
            switch setting {
            case let .manual(from, to): nightMode = NightMode(mode: "time", force: force, fromSeconds: from, toSeconds: to)
            case .automatic: nightMode = NightMode(mode: "local", force: force)
            }
        }
        // Only the selected day/night themes are part of this appearance. Historical theme
        // caches can grow without bound and must not silently disable profile publication.
        let references = [settings.theme, settings.automaticThemeSwitchSetting.theme].filter { Theme($0) != nil }
        let indices = Set(references.map(\.index))
        let wallpaperIndices = Set(references.flatMap { [$0.index, coloredThemeIndex(reference: $0, accentColor: settings.themeSpecificAccentColors[$0.index])] })
        let localWallpaperIndices = Set(references.flatMap { reference -> [Int64] in
            let accent = settings.themeSpecificAccentColors[reference.index]
            if let wallpaper = accent?.wallpaper, Wallpaper(wallpaper) == nil {
                return [reference.index, coloredThemeIndex(reference: reference, accentColor: accent)]
            }
            return []
        })
        var capturedWallpapers = settings.themeSpecificChatWallpapers.filter { wallpaperIndices.contains($0.key) }
        for reference in references {
            if case let .cloud(cloud) = reference, let wallpaper = cloud.resolvedWallpaper,
               capturedWallpapers[reference.index] == nil {
                capturedWallpapers[reference.index] = wallpaper
            }
        }
        return PatchgramProfileAppearance(
            theme: Theme(settings.theme), nightTheme: Theme(settings.automaticThemeSwitchSetting.theme),
            resetAccentIndices: indices.filter { settings.themeSpecificAccentColors[$0] == nil }.sorted().map(String.init),
            resetWallpaperIndices: wallpaperIndices.filter { capturedWallpapers[$0] == nil && !localWallpaperIndices.contains($0) }.sorted().map(String.init),
            resetBaseThemeIndices: indices.filter { settings.themePreferredBaseTheme[$0] == nil }.sorted().map(String.init),
            preferredBaseThemes: Dictionary(uniqueKeysWithValues: settings.themePreferredBaseTheme.filter { indices.contains($0.key) }.map { (String($0.key), $0.value.rawValue) }),
            accents: settings.themeSpecificAccentColors.filter { indices.contains($0.key) }.sorted(by: { $0.key < $1.key }).map { key, value in
                Accent(themeIndex: String(key), index: value.index, baseColor: value.baseColor.rawValue, color: value.accentColor,
                       bubbleColors: value.bubbleColors, wallpaper: value.wallpaper.flatMap(Wallpaper.init), themeColorIndex: value.themeIndex.map(String.init))
            },
            wallpapers: capturedWallpapers.sorted(by: { $0.key < $1.key }).compactMap { key, value in
                Wallpaper(value).map { WallpaperEntry(themeIndex: String(key), wallpaper: $0) }
            },
            useSystemFont: settings.useSystemFont, fontSize: settings.fontSize.rawValue, listsFontSize: settings.listsFontSize.rawValue,
            bubbleRadius: settings.chatBubbleSettings.mainRadius, auxiliaryBubbleRadius: settings.chatBubbleSettings.auxiliaryRadius,
            mergeBubbleCorners: settings.chatBubbleSettings.mergeBubbleCorners, largeEmoji: settings.largeEmoji,
            reduceMotion: settings.reduceMotion, nightMode: nightMode
        )
    }

    public var themeSlugs: Set<String> { Set([theme?.slug, nightTheme?.slug].compactMap { $0 }) }
    public var wallpaperSlugs: Set<String> {
        Set((wallpapers.map(\.wallpaper) + accents.compactMap(\.wallpaper)).compactMap(\.slug))
    }

    public func applied(to current: PresentationThemeSettings, themes: [String: PresentationCloudTheme], wallpapers resolvedWallpapers: [String: TelegramWallpaper]) -> PresentationThemeSettings {
        guard self.isValid else { return current }
        var result = current
        for key in resetAccentIndices ?? [] { if let index = Int64(key) { result.themeSpecificAccentColors.removeValue(forKey: index) } }
        for key in resetWallpaperIndices ?? [] { if let index = Int64(key) { result.themeSpecificChatWallpapers.removeValue(forKey: index) } }
        for key in resetBaseThemeIndices ?? [] { if let index = Int64(key) { result.themePreferredBaseTheme.removeValue(forKey: index) } }
        if let theme = theme?.resolved(themes: themes) { result.theme = theme }
        if let theme = nightTheme?.resolved(themes: themes) { result.automaticThemeSwitchSetting.theme = theme }
        for (key, value) in preferredBaseThemes {
            if let index = Int64(key), let base = TelegramBaseTheme(rawValue: value) { result.themePreferredBaseTheme[index] = base }
        }
        // Merge represented entries: a profile must not erase recipient-only themes or local photos.
        for accent in accents {
            guard let index = Int64(accent.themeIndex), let base = PresentationThemeBaseColor(rawValue: accent.baseColor) else { continue }
            var value = PresentationThemeAccentColor(index: accent.index, baseColor: base, accentColor: accent.color, bubbleColors: accent.bubbleColors,
                wallpaper: accent.wallpaper?.resolved(wallpapers: resolvedWallpapers) ?? result.themeSpecificAccentColors[index]?.wallpaper)
            value.themeIndex = accent.themeColorIndex.flatMap(Int64.init)
            result.themeSpecificAccentColors[index] = value
        }
        for entry in wallpapers {
            if let index = Int64(entry.themeIndex), let wallpaper = entry.wallpaper.resolved(wallpapers: resolvedWallpapers) {
                result.themeSpecificChatWallpapers[index] = wallpaper
            }
        }
        result.useSystemFont = useSystemFont
        if let value = PresentationFontSize(rawValue: fontSize) { result.fontSize = value }
        if let value = PresentationFontSize(rawValue: listsFontSize) { result.listsFontSize = value }
        result.chatBubbleSettings = PresentationChatBubbleSettings(mainRadius: bubbleRadius, auxiliaryRadius: auxiliaryBubbleRadius, mergeBubbleCorners: mergeBubbleCorners)
        result.largeEmoji = largeEmoji; result.reduceMotion = reduceMotion
        result.automaticThemeSwitchSetting.force = nightMode.force
        switch nightMode.mode {
        case "system": result.automaticThemeSwitchSetting.trigger = .system
        case "none": result.automaticThemeSwitchSetting.trigger = .explicitNone
        case "time":
            if let from = nightMode.fromSeconds, let to = nightMode.toSeconds { result.automaticThemeSwitchSetting.trigger = .timeBased(setting: .manual(fromSeconds: from, toSeconds: to)) }
        case "brightness":
            if let threshold = nightMode.brightness { result.automaticThemeSwitchSetting.trigger = .brightness(threshold: threshold) }
        default: break
        }
        return result
    }
}

private let patchgramNativeAppearancePrefix = Data("BGAP1".utf8)

extension PatchgramProfilePayload {
    public static func capture(from settings: PatchgramSettings, appearance: PresentationThemeSettings, accountId: Int64? = nil) -> PatchgramProfilePayload {
        var result = capture(from: settings, accountId: accountId)
        let portable = PatchgramProfileAppearance.capture(from: appearance)
        result.appearance = portable.isValid ? portable : nil
        // Theme settings contain RawObjectData, which only the native Postbox encoder can handle.
        if let data = try? EngineAdaptedPostboxEncoder().encode(appearance) {
            result.localAppearance = patchgramNativeAppearancePrefix + data
        }
        return result
    }

    /// Only locally captured profiles retain this section. Both shareable() and
    /// sanitizedForImport() strip it before any external profile can reach this decoder.
    public var localAppearanceSettings: PresentationThemeSettings? {
        guard let localAppearance,
              localAppearance.count > patchgramNativeAppearancePrefix.count,
              localAppearance.starts(with: patchgramNativeAppearancePrefix) else {
            // Earlier JSON snapshots use the portable appearance section instead. Feeding them
            // to either native-theme JSON decoding or the binary decoder can trap.
            return nil
        }
        return try? EngineAdaptedPostboxDecoder().decode(PresentationThemeSettings.self, from: Data(localAppearance.dropFirst(patchgramNativeAppearancePrefix.count)))
    }

    public func appearanceChanges(against settings: PresentationThemeSettings) -> Bool {
        if let local = localAppearanceSettings {
            if !(local == settings) { return true }
            return local.themeSpecificAccentColors.contains { key, value in
                guard let current = settings.themeSpecificAccentColors[key] else { return true }
                return value.wallpaper != current.wallpaper || value.themeIndex != current.themeIndex
            }
        }
        guard let appearance else { return false }
        var current = PatchgramProfileAppearance.capture(from: settings)
        // An omitted local asset is deliberately not a request to erase another device's choice.
        if appearance.theme == nil { current.theme = nil }
        if appearance.nightTheme == nil { current.nightTheme = nil }
        let accentKeys = Set(appearance.accents.map(\.themeIndex))
        let wallpaperKeys = Set(appearance.wallpapers.map(\.themeIndex))
        current.accents = current.accents.filter { accentKeys.contains($0.themeIndex) }.map { accent in
            var value = accent
            if appearance.accents.first(where: { $0.themeIndex == accent.themeIndex })?.wallpaper == nil {
                value.wallpaper = nil
            }
            return value
        }
        current.wallpapers = current.wallpapers.filter { wallpaperKeys.contains($0.themeIndex) }
        current.preferredBaseThemes = current.preferredBaseThemes.filter { appearance.preferredBaseThemes[$0.key] != nil }
        for key in appearance.resetAccentIndices ?? [] {
            if let index = Int64(key), settings.themeSpecificAccentColors[index] != nil { return true }
        }
        for key in appearance.resetWallpaperIndices ?? [] {
            if let index = Int64(key), settings.themeSpecificChatWallpapers[index] != nil { return true }
        }
        for key in appearance.resetBaseThemeIndices ?? [] {
            if let index = Int64(key), settings.themePreferredBaseTheme[index] != nil { return true }
        }
        current.resetAccentIndices = appearance.resetAccentIndices
        current.resetWallpaperIndices = appearance.resetWallpaperIndices
        current.resetBaseThemeIndices = appearance.resetBaseThemeIndices
        if appearance.nightMode.mode == "local" {
            current.nightMode = PatchgramProfileAppearance.NightMode(mode: "local", force: settings.automaticThemeSwitchSetting.force)
        }
        return appearance != current
    }
}
