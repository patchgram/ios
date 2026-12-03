import SwiftUI

/// One line of text that fits when it can and glides when it cannot.
///
/// A short string renders as plain static text. One too wide for its slot becomes a slow
/// ping-pong marquee instead of truncating: the line drifts to show its tail, pauses, and
/// drifts back, with both edges dissolved through a short gradient mask so the letters fade
/// out instead of being guillotined at the clip edge.
struct MarqueeText: View {
    let text: String
    var font: Font = .body

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text)
                .font(font)
                .lineLimit(1)
                .fixedSize()
            ScrollingMarquee(text: text, font: font)
        }
    }
}

private struct ScrollingMarquee: View {
    let text: String
    let font: Font

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var slid = false

    /// Width of the dissolve at each edge.
    private static let edgeFade: CGFloat = 10
    /// Glide speed. Points per second — slow enough to read while it moves.
    private static let speed: CGFloat = 25

    var body: some View {
        // The layout element is an invisible copy of the text with no fixedSize: it reports the
        // line height and accepts whatever width the row proposes. The visible, full-width copy
        // rides in an overlay, which never influences layout — the earlier attempt put the
        // rigid text in the layout itself under a frame(maxWidth:.infinity), and a frame's
        // width is never smaller than its child, so the whole row silently grew wider than the
        // card and shoved its neighbours off the trailing edge.
        Text(text)
            .font(font)
            .lineLimit(1)
            .opacity(0)
            .accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
            .overlay(alignment: .leading) {
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                    .offset(x: slid ? -max(0, textWidth - containerWidth) : 0)
            }
            .clipped()
            // The fades ride the same animation as the glide, so each edge dissolves only while
            // letters are actually disappearing past it: at rest the first letter is whole and
            // the tail fades; at the far end the reverse.
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: slid ? Self.edgeFade : 0)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: slid ? 0 : Self.edgeFade)
                }
            )
            .task {
                // Let both measurements land and the row settle before anything moves.
                try? await Task.sleep(for: .seconds(1))
                let distance = textWidth - containerWidth
                guard distance > 0 else { return }
                withAnimation(.linear(duration: Double(distance / Self.speed)).repeatForever(autoreverses: true)) {
                    slid = true
                }
            }
    }
}
