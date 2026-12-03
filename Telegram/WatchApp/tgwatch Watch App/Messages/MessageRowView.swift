import SwiftUI

struct MessageRowView: View {
    let row: MessageRow
    let onPhotoTap: (PhotoVisual) -> Void
    let onVideoTap: (VideoVisual) -> Void
    let onVideoNoteTap: (VideoNoteVisual) -> Void
    let onPollTap: (Int64, PollVisual) -> Void
    var index: Int = 0
    var count: Int = 1
    var onToggleReaction: ((Int64, CachedReaction) -> Void)? = nil
    var onBubbleLongPress: ((MessageBubble) -> Void)? = nil
    var onEnterTopEdge: (() -> Void)? = nil
    var onEnterBottomEdge: (() -> Void)? = nil
    var onIncomingBubbleVisible: ((Int64) -> Void)? = nil

    var body: some View {
        rowBody
            .onScrollVisibilityChange(threshold: 0.01) { visible in
                guard visible else { return }
                if index <= 2 { onEnterTopEdge?() }
                if index >= count - 3 { onEnterBottomEdge?() }
            }
    }

    @ViewBuilder
    private var rowBody: some View {
        switch row {
        case .bubble(let b):
            MessageBubbleView(bubble: b, onPhotoTap: onPhotoTap, onVideoTap: onVideoTap, onVideoNoteTap: onVideoNoteTap, onPollTap: onPollTap, onToggleReaction: { onToggleReaction?($0, $1) })
                .onScrollVisibilityChange(threshold: 0.5) { visible in
                    guard visible, !b.isOutgoing else { return }
                    onIncomingBubbleVisible?(b.messageId)
                }
                // A plain long press, not a gesture that competes with the crown or taps —
                // media bubbles keep their own onTap, the press only has to be longer.
                .onLongPressGesture(minimumDuration: 0.5) {
                    onBubbleLongPress?(b)
                }
        case .service(let s):      ServiceMessageView(line: s)
        case .daySeparator(let d): DaySeparatorView(label: d)
        case .unreadDivider:       UnreadDividerView()
        }
    }
}
