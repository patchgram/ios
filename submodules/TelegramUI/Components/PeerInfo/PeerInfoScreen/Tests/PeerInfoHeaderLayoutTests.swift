import Foundation
import CoreGraphics


@main
struct PeerInfoHeaderLayoutTests {
    static func main() {
        for band in [CGRect(x: 0, y: 0, width: 428, height: 0), CGRect(x: 32, y: 0, width: 360, height: 0)] {
            for leading: CGFloat in [0, 26, 84] {
                for trailing: CGFloat in [0, 30, 100] {
                    let x = PeerInfoHeaderLayout.textOrigin(textWidth: 160, leadingWidth: leading, trailingWidth: trailing, band: band)
                    let row = CGRect(x: x - leading, y: 0, width: leading + 160 + trailing, height: 20)
                    precondition(abs(row.midX - band.midX) < 0.001, "all badges must contribute to the centered group")
                }
            }
            for rating: CGFloat in [0, 18, 31] {
                let x = PeerInfoHeaderLayout.textOrigin(textWidth: 64, leadingWidth: rating, trailingWidth: 0, band: band)
                precondition(abs((x - rating + (rating + 64) / 2) - band.midX) < 0.001, "rating and status must center together")
            }
            for statusBottom: CGFloat in [200, 224, 400] {
                let balance = PeerInfoHeaderLayout.balanceFrame(size: CGSize(width: 120, height: 20), statusBottom: statusBottom, band: band)
                precondition(balance.midX == band.midX)
                precondition(balance.minY - statusBottom == 8)
                precondition(PeerInfoHeaderLayout.musicOrigin(balanceFrame: balance) - balance.maxY == 8)
            }
        }
        for width: CGFloat in [288, 360, 600] {
            for balanceWidth: CGFloat in [80, 120, width * 0.4] {
                for musicWidth: CGFloat in [80, width - balanceWidth - 8] {
                    let band = CGRect(x: 16, y: 0, width: width, height: 0)
                    let frames = PeerInfoHeaderLayout.sharedMusicBalanceFrames(musicSize: CGSize(width: musicWidth, height: 28), balanceSize: CGSize(width: balanceWidth, height: 28), band: band, originY: 250)
                    precondition(frames.balance.minX - frames.music.maxX == 8)
                    precondition(frames.balance.midY == frames.music.midY)
                    precondition(abs((frames.music.minX + frames.balance.maxX) * 0.5 - band.midX) < 1)
                    precondition(frames.music.minX >= band.minX && frames.balance.maxX <= band.maxX)
                }
            }
        }
        precondition(PeerInfoHeaderLayout.balanceReservation(hasMusic: false) == 28)
        precondition(PeerInfoHeaderLayout.balanceReservation(hasMusic: true) == 36)
        print("profile header geometry: centered title/status, separate balance and 18 shared music/balance layouts passed")

        // Expanded photo. Every phone in portrait keeps min(width, containerHeight - 61), with the
        // profile's 98pt block and the 60pt Settings / My Profile one.
        let phones: [CGSize] = [
            CGSize(width: 375, height: 667), CGSize(width: 393, height: 852), CGSize(width: 430, height: 932),
            CGSize(width: 320, height: 568), CGSize(width: 414, height: 736), CGSize(width: 375, height: 812),
            CGSize(width: 360, height: 780), CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)
        ]
        for size in phones {
            for block: CGFloat in [98, 60] {
                let height = PeerInfoHeaderLayout.expandedAvatarHeight(width: size.width, containerHeight: size.height, bottomBlockHeight: block, capsShortContainer: true)
                precondition(height == min(size.width, size.height - 61), "a phone in portrait keeps its expanded photo")
            }
        }
        // Pads never cap, although their landscape detail columns (683x768 and up) are short enough to.
        let pads: [CGSize] = [
            CGSize(width: 448, height: 1024), CGSize(width: 683, height: 768), CGSize(width: 424, height: 1133),
            CGSize(width: 756, height: 744), CGSize(width: 500, height: 1180), CGSize(width: 787, height: 820),
            CGSize(width: 796, height: 834), CGSize(width: 683, height: 1366), CGSize(width: 911, height: 1024),
            CGSize(width: 768, height: 1024), CGSize(width: 1024, height: 768)
        ]
        for size in pads {
            for block: CGFloat in [98, 60] {
                let height = PeerInfoHeaderLayout.expandedAvatarHeight(width: size.width, containerHeight: size.height, bottomBlockHeight: block, capsShortContainer: false)
                precondition(height == min(size.width, size.height - 61), "a pad keeps its expanded photo")
            }
        }
        // A landscape container never shows the expanded photo, and keeps its value (folded Duo, 678x466).
        precondition(PeerInfoHeaderLayout.expandedAvatarHeight(width: 678, containerHeight: 466, bottomBlockHeight: 98, capsShortContainer: true) == 405)
        // iPhone Duo's split detail column: today 608 + 98 = 706 > 669 put the buttons off screen. The
        // photo gives way so the header leaves a quarter of the column to the list.
        let duoDetail = PeerInfoHeaderLayout.expandedAvatarHeight(width: 631, containerHeight: 669, bottomBlockHeight: 98, capsShortContainer: true)
        precondition(duoDetail == 403)
        precondition(669 - (duoDetail + 98) >= 669 * 0.25)
        precondition(PeerInfoHeaderLayout.expandedAvatarHeight(width: 631, containerHeight: 669, bottomBlockHeight: 60, capsShortContainer: true) == 441)
        // Any portrait container: never taller than before, never below half the width, and a capped
        // photo leaves the list its reveal unless it reached that minimum.
        var cappedCount = 0
        for width in stride(from: CGFloat(280), through: 720, by: 20) {
            for containerHeight in stride(from: width, through: 1100, by: 17) {
                for block: CGFloat in [98, 60] {
                    let previous = min(width, containerHeight - 61)
                    let height = PeerInfoHeaderLayout.expandedAvatarHeight(width: width, containerHeight: containerHeight, bottomBlockHeight: block, capsShortContainer: true)
                    let minimum = min(previous, floor(width * 0.5))
                    precondition(height <= previous && height >= minimum)
                    if height < previous {
                        cappedCount += 1
                        let reveal = max(120.0, containerHeight * 0.25)
                        precondition(containerHeight - height - block >= reveal - 1.0 || height == minimum)
                    }
                }
            }
        }
        precondition(cappedCount > 0)

        // Narrow name row with budgeted strips: no navigation reservation at rest, all of it once
        // collapsed, and never less than the name had with unconstrained strips.
        precondition(PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: 122, unbudgetedWidth: 84, navigationReservation: 60, collapseFraction: 0) == 122)
        precondition(PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: 122, unbudgetedWidth: 84, navigationReservation: 60, collapseFraction: 1) == 84)
        precondition(PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: 200, unbudgetedWidth: 84, navigationReservation: 60, collapseFraction: 0.5) == 170)
        precondition(PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: 200, unbudgetedWidth: 84, navigationReservation: 60, collapseFraction: 1) == 140)
        precondition(PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: 150, unbudgetedWidth: 90, navigationReservation: 0, collapseFraction: 1) == 150)
        // Only a row narrower than every phone's full portrait width budgets its strips.
        precondition(PeerInfoHeaderLayout.narrowTitleRowWidth <= 375 && 320 < PeerInfoHeaderLayout.narrowTitleRowWidth)
        print("profile header geometry: expanded photo cap (phones, pads, iPhone Duo, \(cappedCount) capped containers) and narrow name row passed")
    }
}
