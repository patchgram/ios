import Foundation

public enum WalletContext {
    public enum SynchronizationError: Error { case network, invalidData }
    // PRODUCTION_MODELS
}
struct CurrencyRate { let currency: String; let rate: Double }
public struct PresentationDateTimeFormat { public let decimalSeparator: String; public let groupingSeparator: String }
// PRODUCTION_CONSUMERS

var failures = 0
func check(_ value: Bool, _ label: String) {
    if !value { failures += 1; print("FAIL: \(label)") }
}
let expected: [(WalletContext.FiatCurrency, String)] = [
    (.usd, "USD"), (.eur, "EUR"), (.rub, "RUB"), (.cny, "CNY"), (.aed, "AED"),
    (.aud, "AUD"), (.azn, "AZN"), (.bam, "BAM"), (.bdt, "BDT"), (.gbp, "GBP"),
    (.inr, "INR"), (.jpy, "JPY"), (.kzt, "KZT"), (.tryCurrency, "TRY"), (.zar, "ZAR")
]
for (currency, code) in expected { check(currency.code == code, "ISO code \(code) returned \(currency.code)") }
let allCodes = WalletContext.FiatCurrency.allCases.map(\.code)
check(Set(allCodes).count == allCodes.count, "Currencies keep unique codes")
check(allCodes.allSatisfy { $0.utf8.count == 3 && $0.utf8.allSatisfy { (65...90).contains($0) } }, "Every supported currency uses a three-letter ISO code")
check(WalletContext.FiatCurrency.usd.rawValue == 0 && WalletContext.FiatCurrency.eur.rawValue == 1 && WalletContext.FiatCurrency.rub.rawValue == 2, "Stored currency IDs are unchanged")
for currency in WalletContext.FiatCurrency.allCases {
    let data = try! JSONEncoder().encode(currency)
    check(try! JSONDecoder().decode(WalletContext.FiatCurrency.self, from: data) == currency, "Persisted currency round trip")
}
let items = walletCurrencyListItems(selectedCurrency: .usd, appLanguageCode: "en_US", fallbackAppLanguageCode: "en", systemLanguageCode: "ru_RU", keyboardLanguageCodes: [])
check(Array(items.prefix(3).map(\.currency)) == [.usd, .eur, .rub], "Currency menu prioritizes app/system region")
check(items.first?.name.lowercased().contains("dollar") == true, "USD menu uses a human-readable name")
check(items.allSatisfy { !$0.name.lowercased().contains("fiatcurrency") }, "Menu never displays Swift type descriptions")
let input = [CurrencyRate(currency: "USD", rate: 1), CurrencyRate(currency: "EUR", rate: 0.9), CurrencyRate(currency: "RUB", rate: 90), CurrencyRate(currency: "TRY", rate: 30)]
switch walletFiatRatesResult(currencyRates: input, tonUsdRate: 2) {
case let .success(rates):
    check(rates.count == 4, "All supplied ISO rates are matched")
    check(rates[.usd]?.unitsPerGram == 2, "USD rate available for default selection")
    check(rates[.rub]?.unitsPerGram == 180, "RUB conversion rate available")
    if let rate = rates[.usd] {
        let value = formatTonFiatValue(700_000_000, rate: rate.unitsPerGram, currencySymbol: WalletContext.FiatCurrency.usd.symbol, dateTimeFormat: PresentationDateTimeFormat(decimalSeparator: ".", groupingSeparator: ","))
        check(value == "$1.40", "Wallet formats default fiat balance instead of a dash")
    }
    if let rate = rates[.rub] {
        let value = formatTonFiatValue(700_000_000, rate: rate.unitsPerGram, currencySymbol: WalletContext.FiatCurrency.rub.symbol, dateTimeFormat: PresentationDateTimeFormat(decimalSeparator: ",", groupingSeparator: " "))
        check(value == "₽126,00", "Localized fiat balance retains decimal separator")
    }
case .failure: check(false, "Fiat rates should load from valid fixture")
}
for bad in [Double.nan, 0, -1, Double.infinity] {
    if case .success = walletFiatRatesResult(currencyRates: input, tonUsdRate: bad) { check(false, "Invalid GRAM rate rejected") }
}
if case .success = walletFiatRatesResult(currencyRates: nil, tonUsdRate: 2) { check(false, "Missing network rates remain unavailable") }
if failures > 0 { exit(1) }
print("PASS: explicit ISO codes, localized currency menu, persisted IDs and fiat rate/balance integration")
