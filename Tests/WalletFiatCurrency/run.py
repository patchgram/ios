#!/usr/bin/env python3
"""Exercise real currency codes, locale menu, rate matching, and balance formatter.

Release mode mirrors Make.py's disabled reflection names, which exposed this bug.
Only app/network DTO types and presentation settings are replaced.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]

def block(source, marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

models = (root / 'submodules/WalletContext/Sources/WalletModels.swift').read_text()
currency = block(models, '    enum FiatCurrency:').replace('    enum FiatCurrency:', '    public enum FiatCurrency:', 1)
rate = block(models, '    struct FiatRate:').replace('    struct FiatRate:', '    public struct FiatRate:', 1)
rates = block((root / 'submodules/WalletContext/Sources/WalletFiatRates.swift').read_text(), 'func walletFiatRatesResult(')
menu = (root / 'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletCurrencyListContextItem.swift').read_text()
menu = menu[menu.index('typealias WalletCurrencyListItem ='):menu.index('final class WalletCurrencyListContextItem:')]
ton = (root / 'submodules/TelegramStringFormatting/Sources/TonFormat.swift').read_text()
formatter = block(ton, 'public func formatFiatValue(') + '\n' + block(ton, 'public func formatTonFiatValue(')
numeric = (root / 'submodules/TelegramPresentationData/Sources/NumericFormat.swift').read_text()
formatter += '\n' + block(numeric, 'public func presentationStringsFormattedNumber(_ count: Int64,')
formatter += '\n' + block(numeric, 'public func presentationStringsFormattedNumber(_ count: Int32,')
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-wallet-fiat-') as temporary:
    folder = Path(temporary)
    main = folder / 'main.swift'
    main.write_text(fixture.replace('// PRODUCTION_MODELS', currency + '\n' + rate)
                   .replace('// PRODUCTION_CONSUMERS', rates + '\n' + menu + '\n' + formatter))
    for name, flags in [('debug', []), ('release', ['-Osize', '-whole-module-optimization', '-Xfrontend', '-disable-reflection-names'])]:
        binary = folder / name
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', *flags, str(main), '-o', str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
        print(f'PASS: {name} currency/menu/rates/fiat balance', flush=True)
