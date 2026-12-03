import Foundation
import CoreGraphics

func expect(_ condition: Bool, _ message: String) {
    guard condition else { fatalError(message) }
}
for width: CGFloat in [320, 375, 414, 768, 1024] {
    for leading: CGFloat in [0, 28, 60, 400, 1600] {
        for trailing: CGFloat in [0, 28, 88, 400, 1600] {
            let band = CGRect(x: 16, y: 0, width: width - 32, height: 0)
            let nameWidth = PeerInfoHeaderLayout.titleTextWidth(availableWidth: band.width, leadingWidth: leading, trailingWidth: trailing)
            expect(nameWidth >= band.width * 0.5, "many badges must preserve at least half the name budget")
            let x = PeerInfoHeaderLayout.boundedTextOrigin(textWidth: nameWidth, leadingWidth: leading, trailingWidth: trailing, band: band)
            expect(x >= band.minX && x + nameWidth <= band.maxX, "long name must stay inside safe horizontal margins")
            if leading + trailing <= band.width * 0.5 {
                expect(abs(x - leading - band.minX) < 0.01, "a fitting full row keeps both badge groups visible")
            }
        }
    }
}
let band = CGRect(x: 16, y: 0, width: 382, height: 0)
let x = PeerInfoHeaderLayout.boundedTextOrigin(textWidth: 100, leadingWidth: 28, trailingWidth: 56, band: band)
expect(abs((x - 28 + (28 + 100 + 56) * 0.5) - band.midX) < 0.01, "short names center with premium status and asymmetric badges")
print("Profile name safe margins, premium/badge reservation and overflow passed")

for width: CGFloat in [320, 375, 414, 768, 1024] {
    for ratingWidth: CGFloat in [0, 18, 32] {
        let availableWidth = width - 32 // Side-column safe insets.
        let statusWidth = PeerInfoHeaderLayout.subtitleTextWidth(availableWidth: availableWidth, sideInset: 36, ratingWidth: ratingWidth)
        let nameWidth = PeerInfoHeaderLayout.titleTextWidth(availableWidth: availableWidth - 120, leadingWidth: 400, trailingWidth: 1600)
        expect(statusWidth > nameWidth, "a large name badge set must not truncate the last-seen status")
        expect(statusWidth + ratingWidth <= availableWidth - 72, "status and level badge keep safe margins")
        let band = CGRect(x: 16, y: 0, width: availableWidth, height: 0)
        let x = PeerInfoHeaderLayout.textOrigin(textWidth: statusWidth, leadingWidth: ratingWidth, trailingWidth: 0, band: band)
        expect(x - ratingWidth >= band.minX + 36 && x + statusWidth <= band.maxX - 36, "status stays centered with its own level badge")
    }
}
expect(PeerInfoHeaderLayout.subtitleTextWidth(availableWidth: 20, sideInset: 36, ratingWidth: 32) == 0, "very narrow status budgets do not become negative")
print("Last-seen status width stays independent of name badges and respects level/safe insets")

// An expanded name has its own row below the avatar; only the collapsed state
// shares horizontal space with navigation buttons.
for width: CGFloat in [320, 375, 428, 768] {
    for badges: CGFloat in [0, 28, 500] {
        let expanded = PeerInfoHeaderLayout.titleTextWidth(availableWidth: width - 32, leadingWidth: 0, trailingWidth: badges)
        let navigation = max(40, PeerInfoHeaderLayout.titleTextWidth(availableWidth: width - 120, leadingWidth: 0, trailingWidth: badges) - 60)
        expect(PeerInfoHeaderLayout.titleWidth(expandedWidth: expanded, navigationWidth: navigation, collapseFraction: 0) == expanded, "expanded name uses the whole safe row even with two navigation buttons")
        expect(PeerInfoHeaderLayout.titleWidth(expandedWidth: expanded, navigationWidth: navigation, collapseFraction: 1) == navigation, "collapsed name retains its existing navigation constraint")
        expect(PeerInfoHeaderLayout.titleWidth(expandedWidth: expanded, navigationWidth: navigation, collapseFraction: 0.5) == (expanded + navigation) * 0.5, "name width follows the existing collapse animation")
    }
}
print("Expanded title widths, badge budgets and unchanged collapsed widths passed")

for width: CGFloat in [320, 375, 428, 768] {
    for fraction: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
        let scale: CGFloat = 1 - fraction * 0.4
        let expanded = width - 32
        let navigation = width - 120
        let rawWidth = PeerInfoHeaderLayout.titleWidth(expandedWidth: expanded, navigationWidth: navigation, collapseFraction: fraction, renderScale: scale)
        let visibleWidth = expanded * (1 - fraction) + navigation * fraction
        expect(abs(rawWidth * scale - visibleWidth) < 0.001, "collapsed title must use its physical navigation budget after scaling")
        let inset: CGFloat = 16 * (1 - fraction) + 60 * fraction
        let band = CGRect(x: inset, y: 0, width: width - inset * 2, height: 0)
        let x = PeerInfoHeaderLayout.scaledTextOrigin(textWidth: rawWidth, leadingWidth: 0, trailingWidth: 0, band: band, scale: scale)
        let visibleX = x + rawWidth * 0.5 * (1 - scale)
        expect(abs(visibleX - band.minX) < 0.001, "unscaled title rect must not shift the scaled name towards Edit")
        expect(abs(visibleX + rawWidth * scale - band.maxX) < 0.001, "name fills the safe band, without entering button hit targets")
    }
}
for leading: CGFloat in [0, 28, 60] {
    for trailing: CGFloat in [0, 28, 60] {
        let scale: CGFloat = 0.6
        let band = CGRect(x: 60, y: 0, width: 308, height: 0)
        let rawWidth = (band.width - (leading + trailing) * scale) / scale
        let x = PeerInfoHeaderLayout.scaledTextOrigin(textWidth: rawWidth, leadingWidth: leading, trailingWidth: trailing, band: band, scale: scale)
        let visibleX = x + rawWidth * 0.5 * (1 - scale)
        expect(abs(visibleX - leading * scale - band.minX) < 0.001, "leading badges stay inside the navigation band")
        expect(abs(visibleX + (rawWidth + trailing) * scale - band.maxX) < 0.001, "premium status and trailing badges stay before navigation controls")
    }
}
print("Scaled navigation name width, centering, premium status and badges passed")
