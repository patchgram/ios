import SwiftUI
import WebPKit
import RLottieKit
import WatchKit

/// One strip of a verified peer's badges for one side of its name — the watch's cut of the iOS
/// `PatchgramBadgeStripComponent`. Each item draws its own artwork: the custom emoji resolved
/// through TDLib, or the built-in Patchgram glyph (accent-tinted) for a badge without one. A
/// custom emoji still resolving shows the glyph in its place, so a verified peer is never bare
/// and the row never reflows when artwork lands. Overflow past `maxIcons` collapses into a
/// "+N" tail, the iOS strip's small-width behaviour.
///
/// Renders as nothing at all for an unverified id or an empty side, which lets callers insert
/// both sides unconditionally around the name.
struct PatchgramBadgeStrip: View {
    enum Side {
        case left
        case right
    }

    let peerId: Int64
    let side: Side
    var iconSize: CGFloat = 15.0
    var maxIcons: Int = 3

    private var store: PatchgramBadgeStore { .shared }

    var body: some View {
        // Reading the store in `body` subscribes the row to @Observable changes: rows drawn
        // before the snapshot (or emoji artwork) arrives repaint when it lands.
        if let badge = store.badge(for: peerId) {
            let items = side == .left ? badge.leftItems : badge.rightItems
            if !items.isEmpty {
                HStack(spacing: 2) {
                    ForEach(Array(items.prefix(maxIcons).enumerated()), id: \.offset) { _, item in
                        PatchgramBadgeIcon(item: item, size: iconSize)
                    }
                    if items.count > maxIcons {
                        Text("+\(items.count - maxIcons)")
                            .font(.system(size: max(9, iconSize - 5), weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                // Images have no text baseline of their own; anchored to ~82% of their height
                // they sit on the neighbouring text's baseline instead of dangling below it.
                .alignmentGuide(.firstTextBaseline) { d in d.height * 0.82 }
                .accessibilityLabel("Patchgram verified")
                .accessibilityIdentifier("patchgramBadge.\(peerId)")
            }
        }
    }
}

/// The single-icon reduction — the primary badge only — for surfaces with room for exactly one
/// mark. Same primary the iOS single-icon surfaces draw (first right-placed item, else first).
struct PatchgramBadgeMark: View {
    let peerId: Int64
    var size: CGFloat = 15.0

    private var store: PatchgramBadgeStore { .shared }

    var body: some View {
        if let badge = store.badge(for: peerId) {
            PatchgramBadgeIcon(item: badge.primary, size: size)
                .alignmentGuide(.firstTextBaseline) { d in d.height * 0.82 }
                .accessibilityLabel("Patchgram verified")
                .accessibilityIdentifier("patchgramBadge.\(peerId)")
        }
    }
}

/// One badge's artwork at one size: custom emoji when it has one (and it resolved), the tinted
/// built-in Patchgram glyph otherwise.
struct PatchgramBadgeIcon: View {
    let item: PatchgramBadgeStore.BadgeItem
    let size: CGFloat

    private var emojiCache: PatchgramEmojiBadgeCache { .shared }

    var body: some View {
        Group {
            if let emojiId = item.customEmojiId {
                if let resolved = emojiCache.resolved[emojiId],
                   let image = patchgramDecodeEmoji(resolved, size: size) {
                    Image(decorative: image, scale: WKInterfaceDevice.current().screenScale)
                        .resizable()
                        .scaledToFit()
                } else {
                    builtInMark
                        .task {
                            emojiCache.resolve(emojiId)
                        }
                }
            } else {
                builtInMark
            }
        }
        .frame(width: size, height: size)
    }

    private var builtInMark: some View {
        Image("PatchgramVerificationBadge")
            .resizable()
            .renderingMode(.template)
            .scaledToFit()
            .foregroundStyle(Color.accentColor)
    }
}

/// A custom-emoji reaction's artwork inside a reaction chip, resolved through the same cache as
/// badge emoji. A generic star stands in while resolving (or forever, for an emoji TDLib cannot
/// give us) — a chip must occupy its slot either way, or the row would reflow when artwork lands.
struct PatchgramReactionEmojiView: View {
    let emojiId: Int64
    var size: CGFloat = 13.0

    private var emojiCache: PatchgramEmojiBadgeCache { .shared }

    var body: some View {
        Group {
            if let resolved = emojiCache.resolved[emojiId],
               let image = patchgramDecodeEmoji(resolved, size: size) {
                Image(decorative: image, scale: WKInterfaceDevice.current().screenScale)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "star.fill")
                    .font(.system(size: size - 3))
                    .foregroundStyle(.secondary)
                    .task {
                        emojiCache.resolve(emojiId)
                    }
            }
        }
        .frame(width: size, height: size)
    }
}

/// One badge-sized frame from the sticker file: WEBP decodes directly; an animated TGS
/// contributes its first frame — a small mark beside a name is no place for a running
/// animation, and rendering one frame once keeps scrolling free of rlottie work.
@MainActor
func patchgramDecodeEmoji(_ resolved: PatchgramEmojiBadgeCache.ResolvedEmoji, size: CGFloat) -> CGImage? {
    if let cached = patchgramDecodedEmojiImages[resolved.localPath] {
        return cached
    }
    let scale = WKInterfaceDevice.current().screenScale
    var image: CGImage? = nil
    switch resolved.format {
    case .webp:
        image = WebPDecoder.decode(url: URL(fileURLWithPath: resolved.localPath))
    case .tgs:
        if let animation = LottieAnimation(tgsFileURL: URL(fileURLWithPath: resolved.localPath)) {
            image = animation.renderFrame(index: 0, size: CGSize(width: size, height: size), scale: scale)
        }
    case .unsupported:
        image = nil
    }
    patchgramDecodedEmojiImages[resolved.localPath] = image
    return image
}

/// Decoded frames by file path (nil = decode failed, remembered so it is not retried per row
/// repaint). Main-actor only, like every caller.
@MainActor private var patchgramDecodedEmojiImages: [String: CGImage?] = [:]

/// The text a badge shows in the profile card — the iOS resolution order verbatim
/// (PeerInfoProfileItems): the badge's own server text; else, for a custom-emoji ("developer")
/// badge, the fixed membership line; else the backend's shared supporter text; else the
/// built-in default. Keep the two literals in sync with `PatchgramVerificationConfiguration`.
@MainActor
func patchgramBadgeDescription(_ item: PatchgramBadgeStore.BadgeItem, legacyDescription: String?) -> String {
    if let text = item.text, !text.isEmpty {
        return text
    }
    if let legacyDescription, !legacyDescription.isEmpty {
        return legacyDescription
    }
    if item.customEmojiId != nil {
        return "is a member of the Patchgram development team."
    }
    if let shared = PatchgramBadgeStore.shared.supporterDescription, !shared.isEmpty {
        return shared
    }
    return "supported the development of Patchgram and received a unique badge."
}
