import Foundation
import TelegramPresentationData
import TelegramStringFormatting
import TextFormat
import PatchgramDesignCore
import TelegramUIPreferences

// Times shown by Patchgram's own functions ("Deleted today at 00:20", "Sent 1 December 2026 at
// 12:00") read in the Patchgram menu language, like the words around them. The stock formatters
// take `PresentationStrings`, the app's language, which mixed the two ("Удалено today at 00:20").
// The 12/24-hour clock, the date order and the seconds still follow the app's date-time format.

private func patchgramMenuLocale() -> Locale {
    switch patchgramCurrentMenuLanguage() {
    case .english:
        return Locale(identifier: "en_US")
    case .russian:
        return Locale(identifier: "ru_RU")
    }
}

/// "today at 00:20", "yesterday at 00:20", or "01.12.26 at 00:20": what
/// `humanReadableStringForTimestamp(…, alwaysShowTime: true, allowYesterday: true)` says, in the
/// Patchgram menu language.
public func patchgramHumanReadableStringForTimestamp(dateTimeFormat: PresentationDateTimeFormat, timestamp: Int32, withSeconds: Bool = timestampsShowSeconds) -> String {
    var t = time_t(timestamp)
    var timeinfo = tm()
    localtime_r(&t, &timeinfo)

    var now = time_t(Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970))
    var timeinfoNow = tm()
    localtime_r(&now, &timeinfoNow)

    let timeString = stringForShortTimestamp(hours: timeinfo.tm_hour, minutes: timeinfo.tm_min, seconds: withSeconds ? timeinfo.tm_sec : nil, dateTimeFormat: dateTimeFormat)

    if timeinfo.tm_year == timeinfoNow.tm_year {
        switch timeinfo.tm_yday - timeinfoNow.tm_yday {
        case 0:
            return patchgramLocalizedFormat("today at %@", timeString)
        case -1:
            return patchgramLocalizedFormat("yesterday at %@", timeString)
        case 1:
            return patchgramLocalizedFormat("tomorrow at %@", timeString)
        default:
            break
        }
    }
    let dateString = stringForTimestamp(day: timeinfo.tm_mday, month: timeinfo.tm_mon + 1, year: timeinfo.tm_year, dateTimeFormat: dateTimeFormat)
    return patchgramLocalizedFormat("%1$@ at %2$@", dateString, timeString)
}

/// "1 December 2026 at 00:20" ("1 декабря 2026 г. в 00:20"): `stringForFullDate` in the Patchgram
/// menu language.
public func patchgramStringForFullDate(dateTimeFormat: PresentationDateTimeFormat, timestamp: Int32, withSeconds: Bool = timestampsShowSeconds) -> String {
    var t = time_t(timestamp)
    var timeinfo = tm()
    localtime_r(&t, &timeinfo)

    let locale = patchgramMenuLocale()
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: "dMMMMy", options: 0, locale: locale)
    let dateString = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))

    let timeString = stringForShortTimestamp(hours: timeinfo.tm_hour, minutes: timeinfo.tm_min, seconds: withSeconds ? timeinfo.tm_sec : nil, dateTimeFormat: dateTimeFormat)
    return patchgramLocalizedFormat("%1$@ at %2$@", dateString, timeString)
}
