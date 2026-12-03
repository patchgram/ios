from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletScreen.swift').read_text()
start = source.index('        func update(\n            component: WalletScreenComponent,')
body = source[start:source.index('            self.isUpdating = true', start)]
policy = next((line.strip() for line in body.splitlines() if line.strip().startswith('let transition = ')), 'let transition = transition')
reset_start = source.index('                self.moneyAppearanceLoaded = false', start)
reset = source[reset_start:source.index('                self.moneyInventoryFinished = false', reset_start)]
cases = '''
final class Wallet {}
struct Component { let walletContext: Wallet }
struct Transition {
    enum Animation { case none, animated }
    let animation: Animation
    func withAnimation(_ value: Animation) -> Transition { Transition(animation: value) }
}
struct Host {
    let moneyInitialAppearancePresented: Bool
    let walletContext: Wallet?
    func layout(component: Component, transition: Transition) -> Transition {
        POLICY
        return transition
    }
}
let wallet = Wallet(), replacement = Wallet()
for incoming in [Transition(animation: .none), Transition(animation: .animated)] {
    for loaded in [false, true] {
        for oldWallet in [nil, wallet, replacement] {
            let actual = Host(moneyInitialAppearancePresented: loaded, walletContext: oldWallet).layout(component: Component(walletContext: wallet), transition: incoming)
            let expected: Transition.Animation = loaded && oldWallet === wallet ? incoming.animation : .none
            precondition(actual.animation == expected, "Initial or replacement card layout must never animate; later updates retain their transition")
        }
    }
}
print("PASS: 12 initial, pending appearance, context replacement and subsequent layout transition cases")
'''.replace('POLICY', policy)
with tempfile.TemporaryDirectory(prefix='wallet-initial-card-layout-') as directory:
    main = Path(directory) / 'main.swift'; main.write_text(cases)
    executable = Path(directory) / 'check'
    subprocess.run(['swiftc', str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
assert 'self.moneyInitialAppearancePresented = false' in reset, 'Replacement wallet must reset the delayed first-layout guard'
print('PASS: initial layout guard resets before asynchronous appearance loading for a replacement wallet')
