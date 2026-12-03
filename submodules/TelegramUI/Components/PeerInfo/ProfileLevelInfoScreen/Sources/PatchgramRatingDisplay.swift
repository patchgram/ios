import Foundation
import TelegramCore

func patchgramShouldPreviewFutureRating(isOwnRating: Bool, defaultView: Int32, currentRating: TelegramStarRating, pendingRating: TelegramStarPendingRating?, timestamp: Int32) -> Bool {
    guard isOwnRating, defaultView == 1, let pendingRating else {
        return false
    }
    return pendingRating.timestamp > timestamp && pendingRating.rating.stars > currentRating.stars
}

func patchgramRatingRemaining(stars: Int64, nextLevelStars: Int64?) -> (stars: Int64, dollars: String)? {
    guard let nextLevelStars else {
        return nil
    }
    let (difference, overflow) = nextLevelStars.subtractingReportingOverflow(stars)
    guard !overflow else {
        return nil
    }
    let remaining = max(0, difference)
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    formatter.minimumFractionDigits = 1
    formatter.maximumFractionDigits = 1
    formatter.roundingMode = .ceiling
    let dollars = Decimal(remaining) * Decimal(15) / Decimal(1000)
    guard let formattedDollars = formatter.string(from: NSDecimalNumber(decimal: dollars)) else {
        return nil
    }
    return (remaining, formattedDollars)
}
