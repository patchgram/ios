import Foundation
import CoreGraphics


/// Geometry shared by the profile's centered text/badge groups and expanded balance row.
enum PeerInfoHeaderLayout {
    static let rowSpacing: CGFloat = 8.0

    static func textOrigin(textWidth: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat, band: CGRect) -> CGFloat {
        return band.midX - (leadingWidth + textWidth + trailingWidth) * 0.5 + leadingWidth
    }

    /// Reserve space for badges without allowing a large badge set to consume the whole name.
    static func titleTextWidth(availableWidth: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat) -> CGFloat {
        let width = max(0.0, availableWidth)
        return max(0.0, width - min(leadingWidth + trailingWidth, width * 0.5))
    }

    /// Keep navigation reservations out of the expanded name's separate row.
    static func titleWidth(expandedWidth: CGFloat, navigationWidth: CGFloat, collapseFraction: CGFloat, renderScale: CGFloat = 1.0) -> CGFloat {
        let fraction = max(0.0, min(1.0, collapseFraction))
        let visibleWidth = expandedWidth * (1.0 - fraction) + navigationWidth * fraction
        return visibleWidth / max(0.001, renderScale)
    }

    /// A name row narrower than this (a split view's 320pt master column, on iPhone Duo unfolded in
    /// landscape) gives its badge strips a width budget once the name would be cut below
    /// `narrowTitleMinimumWidth`. Every phone's full portrait width from 375pt up is wider.
    static let narrowTitleRowWidth: CGFloat = 375.0
    static let narrowTitleMinimumWidth: CGFloat = 120.0

    /// The name's width in a budgeted narrow row: the navigation reservation (Search/Edit) applies only
    /// as the name collapses into the bar, and the name never gets less than it had with unconstrained
    /// strips (`unbudgetedWidth`, the reservation already taken out).
    static func narrowTitleWidth(budgetedWidth: CGFloat, unbudgetedWidth: CGFloat, navigationReservation: CGFloat, collapseFraction: CGFloat) -> CGFloat {
        let width = titleWidth(expandedWidth: budgetedWidth, navigationWidth: budgetedWidth - navigationReservation, collapseFraction: collapseFraction)
        return max(unbudgetedWidth, width)
    }

    /// The expanded photo's height, without the block the header adds under it (the name, status and
    /// action buttons drawn over the photo's bottom: 98pt on a profile, 60pt in Settings and My Profile).
    ///
    /// It is `min(width, containerHeight - 61)` wherever that leaves a quarter of the container (120pt at
    /// least) for the list beneath the header: every phone in portrait except iPhone Duo. A shorter
    /// container, the Duo's 631x669 split detail column, would otherwise push the buttons off screen and
    /// leave no list to drag, since the header takes every touch it covers; there the photo gives way,
    /// down to half its width (the Duo's 466x678 and 669x951 screens lose 56 and 54pt to the same rule).
    /// Pads keep the old value (`capsShortContainer: false`), and so does a landscape container, which
    /// never shows the expanded photo.
    static func expandedAvatarHeight(width: CGFloat, containerHeight: CGFloat, bottomBlockHeight: CGFloat, capsShortContainer: Bool) -> CGFloat {
        let height = min(width, containerHeight - 61.0)
        guard capsShortContainer, width <= containerHeight else {
            return height
        }
        let listReveal = max(120.0, containerHeight * 0.25)
        if containerHeight - height - bottomBlockHeight >= listReveal {
            return height
        }
        let minimumHeight = min(height, floor(width * 0.5))
        return max(minimumHeight, floor(containerHeight - bottomBlockHeight - listReveal))
    }

    /// Position an unscaled title rect so its rendered text and badge group stay centered.
    static func scaledTextOrigin(textWidth: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat, band: CGRect, scale: CGFloat) -> CGFloat {
        let visibleX = self.boundedTextOrigin(textWidth: textWidth * scale, leadingWidth: leadingWidth * scale, trailingWidth: trailingWidth * scale, band: band)
        return visibleX - textWidth * (1.0 - scale) * 0.5
    }

    /// The status has its own row: name badges must never reduce its text budget.
    static func subtitleTextWidth(availableWidth: CGFloat, sideInset: CGFloat, ratingWidth: CGFloat) -> CGFloat {
        return max(0.0, availableWidth - sideInset * 2.0 - ratingWidth)
    }

    /// Center a fitting row; for overflowing badge rows keep the name visible and scroll the badges.
    static func boundedTextOrigin(textWidth: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat, band: CGRect) -> CGFloat {
        return max(band.minX, min(band.maxX - textWidth, textOrigin(textWidth: textWidth, leadingWidth: leadingWidth, trailingWidth: trailingWidth, band: band)))
    }

    static func balanceReservation(hasMusic: Bool) -> CGFloat {
        return 20.0 + rowSpacing * (hasMusic ? 2.0 : 1.0)
    }

    static func balanceFrame(size: CGSize, statusBottom: CGFloat, band: CGRect) -> CGRect {
        return CGRect(x: band.midX - size.width * 0.5, y: statusBottom + rowSpacing, width: size.width, height: size.height)
    }

    static func musicOrigin(balanceFrame: CGRect) -> CGFloat {
        return balanceFrame.maxY + rowSpacing
    }
    static func sharedMusicBalanceFrames(musicSize: CGSize, balanceSize: CGSize, band: CGRect, originY: CGFloat) -> (music: CGRect, balance: CGRect) {
        let startX = floor(band.midX - (musicSize.width + rowSpacing + balanceSize.width) * 0.5)
        let music = CGRect(origin: CGPoint(x: startX, y: originY), size: musicSize)
        let balance = CGRect(x: music.maxX + rowSpacing, y: music.midY - balanceSize.height * 0.5, width: balanceSize.width, height: balanceSize.height)
        return (music, balance)
    }

}
