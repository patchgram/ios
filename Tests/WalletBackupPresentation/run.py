from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/Wallet/WalletImportScreen/Sources/WalletImportScreen.swift').read_text()
start = source.index('            let displaysPasteButton = ')
# Stop at the next statement at the declaration's indentation, not at a
# later layout loop that may have unrelated controls inserted before it.
end = start + re.search(r'\n {12}\S', source[start:]).start()
expression = source[start:end].strip() + '\nreturn displaysPasteButton'
fixture = '''import Foundation
struct PastePolicy {
    var isPrivateKeyMode: Bool
    var hasPasteboardText: Bool
    var words: [String]
    func showsPaste(isVerificationMode: Bool) -> Bool {
        EXPRESSION
    }
}
var failures = 0
var checks = 0
func check(_ value: Bool, _ message: String) {
    checks += 1
    if !value { failures += 1; print("FAIL: " + message) }
}
check(PastePolicy(isPrivateKeyMode: true, hasPasteboardText: true, words: [""]).showsPaste(isVerificationMode: true), "a saved private-key backup can be pasted during confirmation")
check(!PastePolicy(isPrivateKeyMode: false, hasPasteboardText: true, words: ["", "", ""]).showsPaste(isVerificationMode: true), "mnemonic word challenge still requires the requested words")
check(!PastePolicy(isPrivateKeyMode: true, hasPasteboardText: false, words: [""]).showsPaste(isVerificationMode: true), "empty clipboard has no Paste action")
check(!PastePolicy(isPrivateKeyMode: true, hasPasteboardText: true, words: ["filled"]).showsPaste(isVerificationMode: true), "a populated field is not overlapped by Paste")
EXTRA_CHECKS
if failures > 0 { exit(1) }
print("Wallet backup presentation: " + String(checks) + " checks passed")
'''.replace('EXPRESSION', expression)
def declaration(text, marker):
    start = text.index(marker)
    brace = text.index('{', start)
    depth = 1
    end = brace + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]
flow = Path(__file__).with_name('FlowFixture.swift').read_text()
settings_source = (root / 'submodules/TelegramUI/Components/Wallet/WalletSettingsScreen/Sources/WalletSettingsScreen.swift').read_text()
display_start = settings_source.index('            let displayWords: [String]', settings_source.index('private func openBackupDisablePhrase'))
display_end = settings_source.index('            let wordsController', display_start)
flow = flow.replace('// PREPARED_DISPLAY_WORDS', settings_source[display_start:display_end] + '\nreturn displayWords')
for marker, declaration_marker in [
    ('// FULL_ROTATION_PROPERTY', 'private var isFullBackupPrivateKeyRotation: Bool'),
    ('// FALLBACK_PROPERTY', 'private var canOfferFullBackupRotation: Bool'),
    ('// ROTATION_TITLE_PROPERTY', 'private var privateKeyRotationTitle: String'),
]:
    flow = flow.replace(marker, declaration(settings_source, declaration_marker).replace('private var', 'var', 1))
fallback_start = settings_source.index('id: "fullBackup"')
fallback_action = declaration(settings_source[fallback_start:], 'action: {')[len('action: '):]
flow = flow.replace('// FALLBACK_ACTION', 'let action: () -> Void = ' + fallback_action + '\naction()')
prepare = declaration(settings_source, 'private func prepareDisableBackup(openWordsWhenReady:')
error_action = declaration(prepare, 'error: {')[len('error: '):]
flow = flow.replace('// PREPARATION_ERROR_ACTION', 'let generation: UInt64 = 1\nlet action: (PreparationErrorFixture) -> Void = ' + error_action + '\naction(error)')
restart_start = settings_source.index('            let updateSecretPhrase = rotatePrivateKey ||')
restart_end = settings_source.index('            self.disableBackupWalletIdentity', restart_start)
flow = flow.replace('// RESTART_MODE', settings_source[restart_start:restart_end])
flow = flow.replace('// LEGACY_ROTATION_PROPERTY', declaration(settings_source, 'private var isLegacyPrivateKeyRotation: Bool').replace('private var', 'var', 1))
flow = flow.replace('// PRIVATE_MODE_PROPERTY', declaration(source, 'private var isPrivateKeyMode: Bool').replace('private var', 'var', 1))
for marker, declaration_marker in [
    ('// SECRET_SELECTION_PROPERTY', 'private var allowsSecretKindSelection: Bool'),
    ('// CURRENT_SECRET_PROPERTY', 'private var currentWalletHoldsPrivateKey: Bool'),
]:
    flow = flow.replace(marker, declaration(source, declaration_marker).replace('private var', 'var', 1))
mode_start = source.index('if previousMode != component.mode')
flow = flow.replace('// FIELD_CONFIGURATION', declaration(source[mode_start:], 'switch component.mode'))
fixture = fixture.replace('EXTRA_CHECKS', flow + '\nEXTRA_CHECKS')
extra = Path(__file__).with_name('main.swift')
fixture = fixture.replace('EXTRA_CHECKS', extra.read_text() if extra.exists() else '')
helper = root / 'submodules/TelegramUI/Components/Wallet/WalletWordsScreen/Sources/WalletPrivateKeyBackupContent.swift'
with tempfile.TemporaryDirectory(prefix='wallet-backup-presentation-') as folder:
    folder = Path(folder)
    (folder/'main.swift').write_text(fixture)
    subprocess.run(['xcrun','swiftc',*([str(helper)] if helper.exists() else []),str(folder/'main.swift'),'-o',str(folder/'tests')],check=True)
    subprocess.run([str(folder/'tests')],check=True)
