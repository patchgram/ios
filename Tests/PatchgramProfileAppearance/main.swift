import Foundation

private var failures: [String] = []
private var checks = 0
private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { failures.append(message) }
}
private func payload(_ appearance: PatchgramProfileAppearance) -> PatchgramProfilePayload {
    PatchgramProfilePayload(appearance: appearance, localAppearance: nil)
}
private func accent(_ color: UInt32 = 0xff00ff, wallpaper: TelegramWallpaper? = nil, themeIndex: Int64? = nil) -> PresentationThemeAccentColor {
    PresentationThemeAccentColor(index: 42, baseColor: .custom, accentColor: color, bubbleColors: [color], wallpaper: wallpaper, themeIndex: themeIndex)
}

// Sender has never customized the selected themes. Recipient has overrides and unrelated history.
do {
    let source = PresentationThemeSettings.defaultSettings
    let portable = PatchgramProfileAppearance.capture(from: source)
    var recipient = source
    recipient.themeSpecificAccentColors[0] = accent()
    recipient.themeSpecificChatWallpapers[0] = .color(0xff0000)
    recipient.themePreferredBaseTheme[0] = .tinted
    recipient.themeSpecificAccentColors[99] = accent(0xabcdef)
    recipient.themeSpecificChatWallpapers[99] = .color(0xabcdef)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(imported.themeSpecificAccentColors[0] == nil, "default palette replaces recipient accent")
    check(imported.themeSpecificChatWallpapers[0] == nil, "default wallpaper replaces recipient override")
    check(imported.themePreferredBaseTheme[0] == nil, "default base theme replaces recipient override")
    check(imported.themeSpecificAccentColors[99] == recipient.themeSpecificAccentColors[99], "unrelated accent survives import")
    check(imported.themeSpecificChatWallpapers[99] == recipient.themeSpecificChatWallpapers[99], "unrelated wallpaper survives import")
    check(!payload(portable).appearanceChanges(against: imported), "successful import matches despite unrelated recipient maps")
    check(portable.applied(to: imported, themes: [:], wallpapers: [:]) == imported, "second import is idempotent")
}

// A sender's local image cannot travel. Its omission must not erase the recipient's wallpaper.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.themeSpecificChatWallpapers[0] = .image(["local-photo"], WallpaperSettings())
    let portable = PatchgramProfileAppearance.capture(from: source)
    var recipient = PresentationThemeSettings.defaultSettings
    recipient.themeSpecificChatWallpapers[0] = .color(0x112233)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(!portable.wallpapers.contains { $0.themeIndex == "0" }, "private photo does not leave the device")
    check(!(portable.resetWallpaperIndices ?? []).contains("0"), "private photo omission is not a reset")
    check(imported.themeSpecificChatWallpapers[0] == .color(0x112233), "recipient wallpaper survives local-photo omission")
    check(!payload(portable).appearanceChanges(against: imported), "omitted local photo does not cause perpetual difference")
}

// An accent may itself reference a local photo; omission must retain the recipient asset too.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.themeSpecificAccentColors[0] = accent(0x334455, wallpaper: .image(["sender-photo"], WallpaperSettings()))
    let portable = PatchgramProfileAppearance.capture(from: source)
    var recipient = PresentationThemeSettings.defaultSettings
    let recipientPhoto = TelegramWallpaper.image(["recipient-photo"], WallpaperSettings())
    recipient.themeSpecificAccentColors[0] = accent(0xff00ff, wallpaper: recipientPhoto)
    recipient.themeSpecificChatWallpapers[0] = .color(0x123456)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(imported.themeSpecificAccentColors[0]?.accentColor == 0x334455, "portable accent color still applies when photo is local")
    check(imported.themeSpecificAccentColors[0]?.wallpaper == recipientPhoto, "recipient accent photo survives omitted sender photo")
    check(!payload(portable).appearanceChanges(against: imported), "retained accent photo does not cause perpetual difference")
    check(imported.themeSpecificChatWallpapers[0] == .color(0x123456), "omitted accent photo also preserves recipient theme wallpaper")
}

// Sharing a device-local theme does not switch another device to an unrelated theme reference.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.theme = .local(PresentationLocalTheme(fileId: 7))
    let portable = PatchgramProfileAppearance.capture(from: source)
    var recipient = PresentationThemeSettings.defaultSettings
    recipient.theme = .builtin(.day)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(portable.theme == nil, "local theme reference is omitted from shared appearance")
    check(imported.theme == recipient.theme, "omitted local theme preserves recipient theme")
    check(!payload(portable).appearanceChanges(against: imported), "omitted local theme does not cause perpetual difference")
}

// Custom color and gradient settings survive JSON transport and use the colored-theme key.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.theme = .builtin(.day)
    source.themeSpecificAccentColors[2] = accent(0x987654)
    source.themeSpecificChatWallpapers[2042] = .gradient(.init(id: nil, colors: [0x112233, 0x445566], settings: WallpaperSettings(motion: true, rotation: 90)))
    source.themePreferredBaseTheme[2] = .day
    let bytes = try JSONEncoder().encode(PatchgramProfileAppearance.capture(from: source))
    let portable = try JSONDecoder().decode(PatchgramProfileAppearance.self, from: bytes)
    let imported = portable.applied(to: .defaultSettings, themes: [:], wallpapers: [:])
    check(imported.themeSpecificAccentColors[2]?.accentColor == 0x987654, "custom accent survives JSON import")
    if case let .gradient(value)? = imported.themeSpecificChatWallpapers[2042] {
        check(value.colors == [0x112233, 0x445566] && value.settings.motion && value.settings.rotation == 90, "gradient colors and motion use its colored-theme key")
    } else {
        check(false, "gradient colors and motion use its colored-theme key")
    }
    check(!payload(portable).appearanceChanges(against: imported), "custom color and gradient match after import")
}

// Appearance v1 already existed without explicit reset arrays; those omissions retain maps.
do {
    var portable = PatchgramProfileAppearance.capture(from: .defaultSettings)
    portable.resetAccentIndices = nil
    portable.resetWallpaperIndices = nil
    portable.resetBaseThemeIndices = nil
    var recipient = PresentationThemeSettings.defaultSettings
    recipient.themeSpecificAccentColors[0] = accent()
    recipient.themeSpecificChatWallpapers[0] = .color(0x112233)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(imported.themeSpecificAccentColors[0] == recipient.themeSpecificAccentColors[0], "pre-reset appearance retains unspecified accent")
    check(imported.themeSpecificChatWallpapers[0] == recipient.themeSpecificChatWallpapers[0], "pre-reset appearance retains unspecified wallpaper")
}

// More than 32 old theme overrides should not prevent sharing the current theme/font selection.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.fontSize = .extraLarge
    source.themeSpecificAccentColors[0] = accent(0x778899)
    for index: Int64 in 100 ... 140 {
        source.themeSpecificAccentColors[index] = accent()
        source.themeSpecificChatWallpapers[index] = .color(0xabcdef)
        source.themePreferredBaseTheme[index] = .tinted
    }
    let captured = PatchgramProfilePayload.capture(from: PatchgramSettings(), appearance: source)
    check(captured.appearance != nil, "historical theme count does not silently drop appearance")
    check(captured.appearance?.isValid == true, "bounded active-theme capture validates")
    let imported = captured.appearance!.applied(to: .defaultSettings, themes: [:], wallpapers: [:])
    check(imported.fontSize == .extraLarge, "font size survives long theme history")
    check(imported.themeSpecificAccentColors[0]?.accentColor == 0x778899, "active accent survives long theme history")
}

// File themes carry their resolved wallpaper on the theme reference, not necessarily in the map.
do {
    let wallpaper = TelegramWallpaper.file(.init(slug: "PublicWallpaper", settings: WallpaperSettings(colors: [0x123456])))
    let cloud = PresentationCloudTheme(theme: TelegramTheme(id: 1000, slug: "PublicTheme"), resolvedWallpaper: wallpaper)
    var source = PresentationThemeSettings.defaultSettings
    source.theme = .cloud(cloud)
    let portable = PatchgramProfileAppearance.capture(from: source)
    check(portable.themeSlugs == ["PublicTheme"], "cloud theme is represented by public slug")
    check(portable.wallpaperSlugs == ["PublicWallpaper"], "embedded resolved wallpaper becomes portable")
    let imported = portable.applied(to: .defaultSettings, themes: ["PublicTheme": cloud], wallpapers: ["PublicWallpaper": wallpaper])
    check(imported.theme == source.theme, "resolved cloud theme applies")
    check(imported.themeSpecificChatWallpapers[source.theme.index] == wallpaper, "embedded wallpaper applies")
    check(!payload(portable).appearanceChanges(against: imported), "cloud theme import matches after wallpaper resolution")
}

// Native equality omits these accent members; the mapping must still notice their changes.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.themeSpecificAccentColors[0] = accent(wallpaper: .color(0x112233), themeIndex: 100)
    let local = PatchgramProfilePayload.capture(from: PatchgramSettings(), appearance: source)
    check(!local.appearanceChanges(against: source), "fresh local snapshot matches its source")
    var wallpaperChanged = source
    wallpaperChanged.themeSpecificAccentColors[0]?.wallpaper = .color(0x445566)
    check(local.appearanceChanges(against: wallpaperChanged), "local snapshot notices accent wallpaper change")
    var themeChanged = source
    themeChanged.themeSpecificAccentColors[0]?.themeIndex = 101
    check(local.appearanceChanges(against: themeChanged), "local snapshot notices accent theme-index change")
}

// Solar schedules stay local; the remote profile must not replace a recipient's own trigger.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.automaticThemeSwitchSetting.trigger = .timeBased(setting: .automatic(latitude: 1, longitude: 2, localizedName: "Private"))
    let portable = PatchgramProfileAppearance.capture(from: source)
    var recipient = PresentationThemeSettings.defaultSettings
    recipient.automaticThemeSwitchSetting.trigger = .brightness(threshold: 0.4)
    let imported = portable.applied(to: recipient, themes: [:], wallpapers: [:])
    check(imported.automaticThemeSwitchSetting.trigger == recipient.automaticThemeSwitchSetting.trigger, "solar profile retains recipient trigger")
    check(!payload(portable).appearanceChanges(against: imported), "retained trigger does not cause perpetual difference")
    var forcedSource = source
    forcedSource.automaticThemeSwitchSetting.force = true
    check(payload(PatchgramProfileAppearance.capture(from: forcedSource)).appearanceChanges(against: imported), "solar schedule still compares the portable force switch")
}

// Nonportable local themes must not publish unreachable palette keys.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.theme = .local(PresentationLocalTheme(fileId: 42))
    source.themeSpecificAccentColors[source.theme.index] = accent()
    let portable = PatchgramProfileAppearance.capture(from: source)
    let imported = portable.applied(to: .defaultSettings, themes: [:], wallpapers: [:])
    check(portable.theme == nil && portable.accents.isEmpty, "local theme references stay local")
    check(!payload(portable).appearanceChanges(against: imported), "local theme omission does not cause perpetual difference")
}

// Crash regression: native theme settings must never be sent to JSONEncoder/JSONDecoder.
do {
    var source = PresentationThemeSettings.defaultSettings
    source.themeSpecificChatWallpapers[0] = .image(["local-photo-resource"], WallpaperSettings())
    let beforeEncode = nativeAppearanceEncodeCalls
    let captured = PatchgramProfilePayload.capture(from: PatchgramSettings(), appearance: source)
    check(nativeAppearanceEncodeCalls == beforeEncode + 1, "capture uses the native Postbox encoder")
    check(captured.localAppearance?.starts(with: Data("BGAP1".utf8)) == true, "local snapshot has a native-format version marker")
    let beforeDecode = nativeAppearanceDecodeCalls
    check(captured.localAppearanceSettings == source, "local photo and theme settings round trip")
    check(nativeAppearanceDecodeCalls == beforeDecode + 1, "restore uses the native Postbox decoder")
    var legacy = captured
    legacy.localAppearance = Data("{}".utf8)
    let decodeCount = nativeAppearanceDecodeCalls
    check(legacy.localAppearanceSettings == nil, "legacy JSON is not passed to the native decoder")
    check(nativeAppearanceDecodeCalls == decodeCount, "unversioned snapshots do not enter native decoding")
    check(legacy.appearance == captured.appearance, "legacy profiles retain their portable appearance fallback")
    legacy.localAppearance = Data("BGAP1".utf8)
    check(legacy.localAppearanceSettings == nil, "empty native snapshots are rejected")
}

if !failures.isEmpty {
    FileHandle.standardError.write(Data((failures.map { "FAIL: " + $0 }.joined(separator: "\n") + "\n\(failures.count) of \(checks) checks failed\n").utf8))
    exit(1)
}
print("PASS: \(checks) appearance mapping checks")
