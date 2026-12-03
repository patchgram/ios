import SwiftUI

struct MessageBubbleView: View {
    let bubble: MessageBubble
    let onPhotoTap: (PhotoVisual) -> Void
    let onVideoTap: (VideoVisual) -> Void
    let onVideoNoteTap: (VideoNoteVisual) -> Void
    let onPollTap: (Int64, PollVisual) -> Void
    /// Toggles one existing reaction chip. Defaulted so the preview fixtures stay valid.
    var onToggleReaction: (Int64, CachedReaction) -> Void = { _, _ in }

    private var style: BubbleStyle { .resolve(isOutgoing: bubble.isOutgoing) }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if bubble.isOutgoing { Spacer(minLength: 16) }
            VStack(alignment: bubble.isOutgoing ? .trailing : .leading, spacing: 1) {
                if let name = bubble.senderName, !bubble.isOutgoing, bubble.sticker == nil {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if let senderUserId = bubble.senderUserId {
                            PatchgramBadgeStrip(peerId: senderUserId, side: .left, iconSize: 12, maxIcons: 1)
                        }
                        Text(name)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(bubble.senderColorIndex.map { avatarPalette[$0] } ?? .secondary)
                            .lineLimit(1)
                        if let senderUserId = bubble.senderUserId {
                            PatchgramBadgeStrip(peerId: senderUserId, side: .right, iconSize: 12, maxIcons: 2)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.bottom, 1)
                }
                if let label = bubble.phoneOnlyLabel {
                    UnsupportedBubbleView(
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader,
                        text: label,
                        // The sender cannot open their own view-once media anywhere.
                        detail: bubble.isOutgoing ? nil : "Can only be opened on your phone"
                    )
                } else if let sticker = bubble.sticker {
                    StickerBubbleView(
                        sticker: sticker,
                        senderName: bubble.senderName,
                        senderColorIndex: bubble.senderColorIndex,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if let photo = bubble.photo {
                    PhotoBubbleView(
                        photo: photo,
                        caption: bubble.body,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader,
                        onTap: onPhotoTap
                    )
                } else if let video = bubble.video {
                    VideoBubbleView(
                        video: video,
                        caption: bubble.body,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader,
                        onTap: { onVideoTap(video) }
                    )
                } else if let note = bubble.videoNote {
                    VideoNoteBubbleView(
                        note: note,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader,
                        onTap: { onVideoNoteTap(note) }
                    )
                } else if let voice = bubble.voiceNote {
                    VoiceNoteBubbleView(
                        note: voice,
                        caption: bubble.body,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if let audio = bubble.audio {
                    AudioBubbleView(
                        audio: audio,
                        caption: bubble.body,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if let document = bubble.document {
                    DocumentBubbleView(
                        document: document,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if let location = bubble.location {
                    LocationBubbleView(
                        location: location,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if let poll = bubble.poll {
                    PollBubbleView(
                        poll: poll,
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader,
                        onVote: { onPollTap(bubble.messageId, poll) }
                    )
                } else if bubble.isUnsupported {
                    UnsupportedBubbleView(
                        isOutgoing: bubble.isOutgoing,
                        replyHeader: bubble.replyHeader
                    )
                } else if bubble.replyHeader == nil, let emojiCount = emojiOnlyCount(bubble.body) {
                    Text(bubble.body)
                        .font(.system(size: jumboEmojiSize(for: emojiCount)))
                } else {
                    textBubbleContent
                }
                if !bubble.reactions.isEmpty {
                    reactionChips
                }
            }
            .overlay(alignment: .bottomLeading) { statusIndicator }
            if !bubble.isOutgoing { Spacer(minLength: 16) }
        }
        .accessibilityIdentifier("bubble.\(bubble.messageId)")
    }

    /// One tappable chip per reaction, mirroring the phone's row under the bubble. A tap
    /// toggles the current user's participation; the repaint arrives with the server's
    /// updateMessageInteractionInfo. Custom-emoji reactions render their artwork through the
    /// badge emoji cache, with a star standing in until it resolves.
    private var reactionChips: some View {
        HStack(spacing: 3) {
            ForEach(Array(bubble.reactions.prefix(4).enumerated()), id: \.offset) { _, reaction in
                Button {
                    onToggleReaction(bubble.messageId, reaction)
                } label: {
                    HStack(spacing: 2) {
                        if let emoji = reaction.emoji {
                            Text(emoji).font(.system(size: 12))
                        } else if let customEmojiId = reaction.customEmojiId {
                            PatchgramReactionEmojiView(emojiId: customEmojiId)
                        }
                        if reaction.count > 1 {
                            Text("\(reaction.count)")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(reaction.isChosen ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.12))
                    )
                }
                .buttonStyle(.plain)
            }
            if bubble.reactions.count > 4 {
                Text("+\(bubble.reactions.count - 4)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 1)
    }

    private func jumboEmojiSize(for count: Int) -> CGFloat {
        switch count {
        case 1:  return 52
        case 2:  return 40
        default: return 32
        }
    }

    private var textBubbleContent: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let header = bubble.replyHeader {
                ReplyHeaderView(header: header, style: BubbleStyle.resolve(isOutgoing: bubble.isOutgoing))
            }
            Text(bubble.body)
                .font(BubbleShape.textFont)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, bubble.replyHeader == nil ? 0 : 3)
        }
        // Design metrics: 11pt side bearing, 5pt above/below the text. With a quote the
        // inset is an even 8 on every side so the quote block sits evenly in the bubble.
        .padding(.horizontal, bubble.replyHeader == nil ? 11 : 8)
        .padding(.vertical, bubble.replyHeader == nil ? 5 : 8)
        .frame(minWidth: BubbleShape.minSize, minHeight: BubbleShape.minSize)
        .background(
            RoundedRectangle(cornerRadius: BubbleShape.cornerRadius)
                .fill(style.fill)
        )
        .foregroundStyle(style.content)
    }

    /// The single outgoing delivery indicator, in the bubble's leading gutter.
    /// Glyphs sit slightly further left than the dot so they clear the bubble edge.
    @ViewBuilder
    private var statusIndicator: some View {
        switch bubble.outgoingStatus {
        case .none:
            EmptyView()
        case .unread:
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
                .offset(x: -11)
        case .pending:
            Image(systemName: "clock")
                .font(.system(size: 8))
                .foregroundStyle(Color.white.opacity(0.7))
                .offset(x: -13)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(.red)
                .offset(x: -13)
        }
    }
}

#if DEBUG
private let previewSampleBubble = MessageBubble(
    messageId: 1, isOutgoing: false, senderName: "Alice",
    body: "this is a reply to text",
    photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil, sticker: nil, location: nil, poll: nil,
    sendingState: .sent,
    replyHeader: ReplyHeader(
        senderName: "Bob",
        snippet: "anchor message earlier in the chat",
        minithumbnail: nil, isOutgoing: false
    )
)

#Preview("Text bubble — with reply (incoming, group)") {
    MessageBubbleView(
        bubble: previewSampleBubble,
        onPhotoTap: { _ in },
        onVideoTap: { _ in },
        onVideoNoteTap: { _ in },
        onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Text bubble — with reply (outgoing)") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 2, isOutgoing: true, senderName: nil,
            body: "ok",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil, sticker: nil, location: nil, poll: nil,
            sendingState: .sent,
            replyHeader: ReplyHeader(
                senderName: "Bob",
                snippet: "anchor",
                minithumbnail: nil, isOutgoing: true
            )
        ),
        onPhotoTap: { _ in },
        onVideoTap: { _ in },
        onVideoNoteTap: { _ in },
        onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Text bubble — colored sender (incoming, group)") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 3, isOutgoing: false, senderName: "Alice",
            body: "colored name above me",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil, sticker: nil, location: nil, poll: nil,
            sendingState: .sent,
            replyHeader: nil,
            senderColorIndex: paletteIndex(for: 200)
        ),
        onPhotoTap: { _ in },
        onVideoTap: { _ in },
        onVideoNoteTap: { _ in },
        onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Emoji only — incoming 1") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 10, isOutgoing: false, senderName: nil, body: "🥰",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil,
            sticker: nil, location: nil, poll: nil, sendingState: .sent, replyHeader: nil
        ),
        onPhotoTap: { _ in }, onVideoTap: { _ in }, onVideoNoteTap: { _ in }, onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Unread outgoing") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 12, isOutgoing: true, senderName: nil,
            body: "delivered but not yet read",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil,
            sticker: nil, location: nil, poll: nil, sendingState: .sent, replyHeader: nil,
            isUnreadOutgoing: true
        ),
        onPhotoTap: { _ in }, onVideoTap: { _ in }, onVideoNoteTap: { _ in }, onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Emoji only — outgoing 3") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 11, isOutgoing: true, senderName: nil, body: "😀🎉🥰",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil,
            sticker: nil, location: nil, poll: nil, sendingState: .sent, replyHeader: nil
        ),
        onPhotoTap: { _ in }, onVideoTap: { _ in }, onVideoNoteTap: { _ in }, onPollTap: { _, _ in }
    )
    .bubblePreview()
}

#Preview("Unsupported message — incoming") {
    MessageBubbleView(
        bubble: MessageBubble(
            messageId: 13, isOutgoing: false, senderName: "Alice", body: "",
            photo: nil, video: nil, videoNote: nil, voiceNote: nil, audio: nil, document: nil,
            sticker: nil, location: nil, poll: nil, sendingState: .sent, replyHeader: nil,
            isUnsupported: true
        ),
        onPhotoTap: { _ in }, onVideoTap: { _ in }, onVideoNoteTap: { _ in }, onPollTap: { _, _ in }
    )
    .bubblePreview()
}
#endif
