import Foundation

// Compact avatar/row scale follows Swiftgram's Compact Chat List. Fit measured content
// instead of dividing the final row blindly, particularly for forum previews and tags.
enum PatchgramCompactChatListLayout {
    static func sidebarWidth(avatarDiameter: CGFloat, leftInset: CGFloat) -> CGFloat {
        return leftInset + avatarDiameter + 6.0
    }

    static func previewOrigin(contentOrigin: CGPoint, titleHeight: CGFloat) -> CGPoint {
        return CGPoint(x: contentOrigin.x - 1.0, y: contentOrigin.y + titleHeight - 2.0)
    }

    static func rowHeight(normalHeight: CGFloat, titleHeight: CGFloat, previewHeight: CGFloat, avatarDiameter: CGFloat, topInset: CGFloat, tagsBottom: CGFloat?) -> CGFloat {
        return max(normalHeight / 1.5, topInset + titleHeight - 2.0 + previewHeight + 6.0, avatarDiameter + 8.0, (tagsBottom ?? 0.0) + 4.0)
    }
}
