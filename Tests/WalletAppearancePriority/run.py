from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[2]
s=(root/'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletGiftStickerCoordinator.swift').read_text()
start=s.index('        let target =',s.index('private func updateStyle()'));line=s[start:s.index('\n',start)]
fixture='''
struct Style: Equatable { let id: Int }
struct Source { let style: Style? }
struct Card { let usesPatchgramAppearance: Bool }
struct Coordinator {
 let card: Card?
 func selected(_ source: Source?) -> Style? {
 SELECTION
 return target
 }
}
let official = Style(id: 7)
precondition(Coordinator(card: Card(usesPatchgramAppearance: false)).selected(Source(style: official)) == official, "use Telegram style when local appearance is disabled")
precondition(Coordinator(card: Card(usesPatchgramAppearance: true)).selected(Source(style: official)) == nil, "explicit local appearance must suppress Telegram color overlay")
precondition(Coordinator(card: nil).selected(Source(style: official)) == official, "preserve server style before card exists")
precondition(Coordinator(card: Card(usesPatchgramAppearance: false)).selected(nil) == nil, "no style remains the stock card")
print("4 wallet appearance priority checks passed")
'''.replace('SELECTION',line)
with tempfile.TemporaryDirectory(prefix='wallet-appearance-priority-') as t:
 p=Path(t);(p/'main.swift').write_text(fixture)
 subprocess.run(['xcrun','swiftc',str(p/'main.swift'),'-o',str(p/'checks')],check=True)
 subprocess.run([str(p/'checks')],check=True)
