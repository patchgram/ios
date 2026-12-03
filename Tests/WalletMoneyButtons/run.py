from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletMoneyButtonAppearance.swift').read_text()
source = source.replace('import UIKit', 'import Foundation\nstruct UIColor: Equatable { let id: Int }')
harness = '''
let gift = UIColor(id: 1), stock = UIColor(id: 2), sticker = UIColor(id: 3)
for progress: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
 let custom = walletMoneyButtonRevealColors(customBackground: gift, from: stock, to: sticker, progress: progress)
 precondition(custom.from == gift && custom.to == gift && custom.progress == 1, "gift background must stay paired with gift text")
 let wave = walletMoneyButtonRevealColors(customBackground: nil, from: stock, to: sticker, progress: progress)
 precondition(wave.from == stock && wave.to == sticker && wave.progress == progress, "stock sticker wave must remain intact")
}
let restored = walletMoneyButtonRevealColors(customBackground: nil, from: gift, to: stock, progress: 1)
precondition(restored.to == stock && restored.progress == 1, "removing custom appearance restores stock palette")
precondition(walletMoneyButtonHeight(isLegacy: true) == 50)
precondition(walletMoneyButtonHeight(isLegacy: false) == 52)
print("PASS: custom gift button palette, stock wave, restoration and legacy/modern height")
'''
with tempfile.TemporaryDirectory() as d:
 p = Path(d) / 'main.swift'; p.write_text(source + harness)
 subprocess.run(['xcrun', 'swift', str(p)], check=True)
view = (root / 'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletScreen.swift').read_text()
assert view.count('height: moneyButtonHeight)') == 2
assert 'let reveal = walletMoneyButtonRevealColors(' in view
assert 'from: reveal.from, to: reveal.to' in view
assert 'progress: reveal.progress' in view
