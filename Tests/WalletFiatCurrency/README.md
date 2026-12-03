# Wallet fiat currency regression

Run `python3 Tests/WalletFiatCurrency/run.py` on a Mac with Xcode.

The runner compiles the actual FiatCurrency model, currency-menu helpers,
fiat-rate mapper, and balance formatter. It runs normally and with the app
Release flags `-Osize -whole-module-optimization -Xfrontend -disable-reflection-names`. These flags previously
made `String(describing: currency)` return a type/raw-value description,
breaking both locale labels and ISO-keyed rate lookup.

Checks cover ISO codes, unique valid codes for all currencies, persisted numeric
IDs and Codable round trips, locale ordering and menu names, USD/RUB conversions,
formatted fiat balances, and unavailable/invalid rates. Rates are synthetic test
fixtures, not market quotes. The harness substitutes only dependency DTOs and
presentation settings; no iOS app is installed and no network is used.

This supplements source compilation; it does not verify a device wallet screen
or App Store delivery.
