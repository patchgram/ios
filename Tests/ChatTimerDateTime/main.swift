import Foundation

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
func date(_ value: String) -> Date {
    return ISO8601DateFormatter().date(from: value)!
}
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
let day = date("2026-10-09T12:00:00Z")
let precise = chatTimerDateTime(day: day, hour: 21, minute: 34, second: 56, calendar: calendar, minimumDate: nil, maximumDate: nil)
check(precise == date("2026-10-09T18:34:56Z"), "Local date and seconds must survive")
let minimum = date("2026-10-09T18:40:00Z")
check(chatTimerDateTime(day: day, hour: 21, minute: 34, second: 56, calendar: calendar, minimumDate: minimum, maximumDate: nil) == minimum, "Past selection must respect minimum")
let maximum = date("2038-01-19T03:14:06Z")
check(chatTimerDateTime(day: maximum, hour: 23, minute: 59, second: 59, calendar: calendar, minimumDate: nil, maximumDate: maximum) == maximum, "Timestamp must stay below Int32 limit")
calendar.timeZone = TimeZone(identifier: "America/New_York")!
let dst = chatTimerDateTime(day: date("2026-03-08T12:00:00Z"), hour: 2, minute: 30, second: 17, calendar: calendar, minimumDate: nil, maximumDate: nil)
check(calendar.component(.day, from: dst) == 8 && calendar.component(.hour, from: dst) == 3 && calendar.component(.second, from: dst) == 17, "Missing DST time must normalize on selected day")
let repeated = chatTimerDateTime(day: date("2026-11-01T12:00:00Z"), hour: 1, minute: 30, second: 45, calendar: calendar, minimumDate: nil, maximumDate: nil)
check(calendar.component(.day, from: repeated) == 1 && calendar.component(.hour, from: repeated) == 1 && calendar.component(.second, from: repeated) == 45, "Repeated DST time must remain on selected day")
let secondOccurrence = date("2026-11-01T06:30:45Z")
check(chatTimerDateTime(day: secondOccurrence, hour: 1, minute: 30, second: 45, calendar: calendar, minimumDate: nil, maximumDate: nil) == secondOccurrence, "Existing second DST occurrence must not shift by an hour")
check(chatTimerDateTime(day: secondOccurrence, hour: 1, minute: 31, second: 46, calendar: calendar, minimumDate: nil, maximumDate: nil) == date("2026-11-01T06:31:46Z"), "Editing minutes must preserve second DST occurrence")
print("ChatTimerDateTime: 7 checks passed")
