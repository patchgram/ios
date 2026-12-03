#!/usr/bin/env python3
"""Run the production balance formatter and both wallet balance call sites on macOS."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]


def block(source, marker):
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


def balance_function(path, name, next_declaration):
    source = (root / path).read_text()
    start = source.index("            let formattedBalance: String")
    end = source.index(next_declaration, start)
    return f"func {name}(_ component: BalanceComponent) -> String {{\n" + source[start:end] + "\nreturn formattedBalance\n}\n"


formatter = block((root / "submodules/TelegramStringFormatting/Sources/TonFormat.swift").read_text(), "public func formatTonAmountText(")
precision = block((root / "submodules/PatchgramPreferences/Sources/PatchgramMoneyAppearance.swift").read_text(), "public enum PatchgramMoneyBalancePrecision:")
card = balance_function(
    "submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletCardComponent.swift",
    "cardBalance", "            let integralText: String",
)
navigation = balance_function(
    "submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletScreen.swift",
    "navigationBalance", "            let formattedFiatBalance: String",
)
fixture = (Path(__file__).parent / "main.swift").read_text()
with tempfile.TemporaryDirectory(prefix="patchgram-wallet-balance-") as temporary:
    folder = Path(temporary)
    main = folder / "main.swift"
    main.write_text(fixture.replace("// PRODUCTION_CODE", "\n".join([formatter, precision, card, navigation])))
    for name, flags in [("debug", []), ("release", ["-Osize", "-whole-module-optimization", "-Xfrontend", "-disable-reflection-names"])]:
        binary = folder / name
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", *flags, str(main), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
        print(f"PASS: {name} wallet balance precision", flush=True)
