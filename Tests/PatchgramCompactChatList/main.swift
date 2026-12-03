import Foundation

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

// Compact previews start at the text edge and fit even with large fonts.
for factor: CGFloat in [0.8, 1.0, 1.4, 2.0] {
    let title: CGFloat = 20 * factor
    let preview: CGFloat = 22 * factor
    let top: CGFloat = 8 * factor
    let origin = CGPoint(x: 70, y: top)
    let previewOrigin = PatchgramCompactChatListLayout.previewOrigin(contentOrigin: origin, titleHeight: title)
    expect(previewOrigin.x == origin.x - 1, "Hidden topic prefixes must not leave an empty horizontal gap")
    let height = PatchgramCompactChatListLayout.rowHeight(normalHeight: 80 * factor, titleHeight: title, previewHeight: preview, avatarDiameter: 40, topInset: top, tagsBottom: nil)
    expect(height >= previewOrigin.y + preview + 4, "Compact row must contain the entire preview")
    expect(height >= 48, "Avatar and touch target must fit")
    expect(height < 80 * factor, "Ordinary rows remain smaller than the full layout")
    let tagged = PatchgramCompactChatListLayout.rowHeight(normalHeight: 80 * factor, titleHeight: title, previewHeight: preview, avatarDiameter: 40, topInset: top, tagsBottom: 90)
    expect(tagged >= 94, "Folder tags cannot overlap the next row")
}
for inset: CGFloat in [10, 16] {
    for diameter: CGFloat in [30, 36, 40] {
        let width = PatchgramCompactChatListLayout.sidebarWidth(avatarDiameter: diameter, leftInset: inset)
        expect(width < 72, "Compact avatars must not leave a full-width sidebar")
        expect(width - inset - diameter == 6, "Sidebar spacing must follow avatar size in both designs")
    }
}
print("Compact row bounds, hidden-prefix spacing, adaptive sidebar and large fonts passed")
