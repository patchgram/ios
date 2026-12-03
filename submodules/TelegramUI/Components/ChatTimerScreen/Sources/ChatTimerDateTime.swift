import Foundation

/// Combines the local calendar day with a time, preserving seconds and the allowed timestamp range.
func chatTimerDateTime(day: Date, hour: Int, minute: Int, second: Int, calendar: Calendar, minimumDate: Date?, maximumDate: Date?) -> Date {
    var components = calendar.dateComponents([.era, .year, .month, .day], from: day)
    components.hour = hour
    components.minute = minute
    components.second = second
    var result = calendar.date(from: components) ?? day
    // A repeated local hour has two timestamps. Keep the original UTC offset when editing it.
    let offsetDifference = calendar.timeZone.secondsFromGMT(for: result) - calendar.timeZone.secondsFromGMT(for: day)
    if offsetDifference != 0 {
        let alternative = result.addingTimeInterval(Double(offsetDifference))
        let fields: Set<Calendar.Component> = [.era, .year, .month, .day, .hour, .minute, .second]
        if calendar.dateComponents(fields, from: alternative) == calendar.dateComponents(fields, from: result) {
            result = alternative
        }
    }
    if let minimumDate, result < minimumDate {
        result = minimumDate
    }
    if let maximumDate, result > maximumDate {
        result = maximumDate
    }
    return result
}
