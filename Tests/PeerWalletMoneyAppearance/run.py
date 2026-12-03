from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[2]
wallet=root/'submodules/TelegramUI/Components/Wallet'
peer=(wallet/'PeerWalletScreen/Sources/PeerWalletScreen.swift').read_text()
receive=(wallet/'WalletReceiveScreen/Sources/WalletReceiveScreen.swift').read_text()
assert 'WalletMoneyAppearanceSource(context: context)' in peer, 'own profile must subscribe to local Customize Money settings'
assert 'context: component.context,' in peer.split('AnyComponent(WalletCardComponent(',1)[1]
assert 'gift: state.moneyAppearance?.gift,' in peer
assert 'balanceDecimalPlaces: state.balanceDecimalPlaces' in peer
assert 'if let moneyAppearance { return moneyAppearance.balanceDecimalPlaces }' in peer
assert 'cardView.usesPatchgramAppearance ? nil : state.stickers.last' in peer
assert 'if peer.id == context.account.peerId' in peer
assert 'if isOwnWallet' in receive and 'WalletMoneyAppearanceSource(context: context)' in receive
assert 'let gift = isOwnWallet && componentState.moneyAppearance?.isLoaded == true ? componentState.moneyAppearance?.gift : context.component.gift' in receive
assert 'gift: state?.moneyAppearance?.gift, isOwnWallet: component.peer.id == component.context.account.peerId' in peer
assert 'gift: gift,' in receive
helper=wallet/'WalletCardComponent/Sources/WalletMoneyAppearanceSource.swift'
s=helper.read_text()
for token in ['moneyAppearanceByAccount[String(context.account.id.int64)]', 'resolvedGift(statusGiftId:', 'WalletGiftStatus.giftId(status:', 'expirationDate', 'loadAll()', 'inventoryLoadSucceeded', 'clearingGift()', 'deinit']:
    assert token in s, token
subprocess.run(['swiftc','-frontend','-parse',str(helper),str(wallet/'PeerWalletScreen/Sources/PeerWalletScreen.swift'),str(wallet/'WalletReceiveScreen/Sources/WalletReceiveScreen.swift')],check=True)
print('PASS: own-account subscription, local gift priority, precision, own QR and remote isolation wiring')

prefs=(root/'submodules/PatchgramPreferences/Sources/PatchgramMoneyAppearance.swift').read_text()
production='\n'.join(line for line in (prefs+'\n'+s).splitlines() if not line.startswith('import '))
with tempfile.TemporaryDirectory(prefix='peer-wallet-money-') as directory:
    main=Path(directory)/'main.swift'
    main.write_text(Path(__file__).with_name('Fixtures.swift').read_text()+'\n'+production+'\n'+Path(__file__).with_name('Cases.swift').read_text())
    subprocess.run(['swiftc',str(main),'-o',str(Path(directory)/'checks')],check=True)
    subprocess.run([str(Path(directory)/'checks')],check=True)
