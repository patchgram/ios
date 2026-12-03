import Foundation

// Only presentation/UI containers are replaced; the formatter, precision enum,
// and balance expressions from both production components are compiled verbatim.
public struct PresentationDateTimeFormat {
    public let decimalSeparator: String
    public let groupingSeparator: String
}
struct BalanceComponent {
    let balance: Int64?
    let balanceDecimalPlaces: Int?
    let dateTimeFormat: PresentationDateTimeFormat
}
// PRODUCTION_CODE

var failures = 0
var checks = 0
func check(_ actual: String, _ expected: String, _ label: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(label): expected \(expected), received \(actual)")
    }
}

let english = PresentationDateTimeFormat(decimalSeparator: ".", groupingSeparator: ",")
let comma = PresentationDateTimeFormat(decimalSeparator: ",", groupingSeparator: " ")
let cases: [(Int64?, PatchgramMoneyBalancePrecision, String)] = [
    // Exact balance from the supplied recording.
    (2_215_245, .tenths, "0"),
    (2_215_245, .hundredths, "0"),
    (2_215_245, .disabled, "0.002215245"),
    (1, .tenths, "0"),
    (1, .hundredths, "0"),
    (9_123_456, .tenths, "0"),
    (9_123_456, .hundredths, "0"),
    (99_999_999, .tenths, "0"),
    (10_000_000, .hundredths, "0.01"),
    (100_000_000, .tenths, "0.1"),
    (119_999_999, .tenths, "0.1"),
    (119_999_999, .hundredths, "0.11"),
    (1_999_999_999, .tenths, "1.9"),
    (1_999_999_999, .hundredths, "1.99"),
    (1_200_000_000, .hundredths, "1.2"),
    (1_000_000_000, .hundredths, "1"),
    (0, .tenths, "0"),
    (nil, .hundredths, "0"),
    (1, .disabled, "0.000000001"),
    (9_123_456, .disabled, "0.009123456"),
    (119_999_999, .disabled, "0.119999999"),
    (1_234_567_891_234, .hundredths, "1,234.56"),
    (Int64.max, .hundredths, "9,223,372,036.85")
]
for (name, render) in [("card", cardBalance), ("navigation", navigationBalance)] {
    for (balance, precision, expected) in cases {
        check(render(BalanceComponent(balance: balance, balanceDecimalPlaces: precision.decimalPlaces, dateTimeFormat: english)), expected, "\(name), \(String(describing: balance)), \(precision)")
    }
    check(render(BalanceComponent(balance: 1_234_567_891_234, balanceDecimalPlaces: 2, dateTimeFormat: comma)), "1 234,56", "\(name) localized separators")
    check(render(BalanceComponent(balance: 9_123_456, balanceDecimalPlaces: nil, dateTimeFormat: comma)), "0,009123456", "\(name) disabled precision with localized separator")
}

// Fees and transactions still reveal nonzero tiny amounts by default.
check(formatTonAmountText(9_123_456, dateTimeFormat: english), "0.009123456", "small transaction remains visible")
check(formatTonAmountText(1, dateTimeFormat: comma, showPlus: true), "+0,000000001", "small incoming transaction keeps sign")
check(formatTonAmountText(-1, dateTimeFormat: english), "-0.000000001", "small outgoing transaction keeps sign")
check(formatTonAmountText(1_000_000_000, dateTimeFormat: english, formatString: { "\($0) GRAM" }), "1 GRAM", "singular currency label")
check(formatTonAmountText(9_123_456, dateTimeFormat: english, formatString: { "\($0) GRAM" }), "0.009123456 GRAM", "small formatted currency amount")

if failures > 0 { exit(1) }
print("PASS: \(checks) checks for both balance components, precision thresholds, full precision, localization, and transaction defaults")
