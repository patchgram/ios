#!/usr/bin/env python3
"""Compile production transaction scheduling, SwiftSignalKit and flock against synthetic data."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
sources = root / 'submodules/TelegramCore/Sources/AccountManager'
source = (sources / 'AccountManagerImpl.swift').read_text()
start = source.index('    fileprivate func transaction<T>(ignoreDisabled:')
end = source.index('    fileprivate func testPasscodeMigration(', start)
transaction = source[start:end]
helper_path = sources / 'AccountManagerTransactionQueue.swift'
helper = helper_path.read_text() if helper_path.exists() else ''
gate_marker = '    fileprivate func setCanBeginTransactions('
if gate_marker in source:
    start = source.index(gate_marker)
    end = source.index('    fileprivate func transaction<T>', start)
    gate = source[start:end]
    property_text = 'private let transactionQueue: AccountManagerTransactionQueue'
    initializer = 'self.transactionQueue = AccountManagerTransactionQueue(queue: queue)'
else:
    # Baseline adapter only exposes the absent lifecycle API. The tested transaction body above
    # remains byte-for-byte production code, which incorrectly starts a transaction after this.
    gate = 'func setCanBeginTransactions(_ value: Bool, afterTransactionIfRunning: @escaping () -> Void) { self.queue.justDispatch(afterTransactionIfRunning) }'
    property_text = ''
    initializer = ''
storage = (sources / 'AccountManagerAtomicStateStorage.swift').read_text()
lock = storage[storage.index('final class AccountManagerAtomicStateLock'):]
fixture = (Path(__file__).parent / 'Fixture.swift').read_text()
fixture = fixture.replace('// PRODUCTION_PROPERTY', property_text).replace('// PRODUCTION_INITIALIZER', initializer)
fixture = fixture.replace('// PRODUCTION_GATE', gate).replace('// PRODUCTION_TRANSACTION', transaction)
environment = dict(os.environ, DEVELOPER_DIR=os.environ.get('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer'))
with tempfile.TemporaryDirectory(prefix='patchgram-account-lifecycle-') as work:
    work = Path(work)
    subprocess.run(['xcrun', 'swiftc', '-emit-library', '-emit-module', '-module-name', 'SwiftSignalKit',
                    *map(str, sorted((root / 'submodules/SSignalKit/SwiftSignalKit/Source').glob('*.swift'))),
                    '-o', str(work / 'libSwiftSignalKit.dylib'), '-emit-module-path', str(work / 'SwiftSignalKit.swiftmodule')], env=environment, check=True)
    main = work / 'main.swift'
    main.write_text(helper + '\n' + fixture + '\n' + lock + '\n' + (Path(__file__).parent / 'main.swift').read_text())
    subprocess.run(['xcrun', 'swiftc', '-I', str(work), '-L', str(work), '-lSwiftSignalKit', str(main), '-o', str(work / 'tests')], env=environment, check=True)
    subprocess.run([str(work / 'tests')], check=True)

    source = (root / 'submodules/TelegramUI/Sources/SharedWakeupManager.swift').read_text()
    start = source.index('    func allowBackgroundTimeExtension(')
    lifecycle = source[start:source.rfind('\n}')]
    completion_marker = 'private final class WakeupCompletion'
    completion = ''
    extra = ''
    if completion_marker in source:
        completion = source[source.index(completion_marker):source.index('public final class SharedWakeupManager')]
        extra = 'private var backgroundTaskCompletions: [UIBackgroundTaskIdentifier: WakeupCompletion] = [:]\nprivate var backgroundTimeExpired = false'
    fixture = (Path(__file__).parent / 'WakeupFixture.swift').read_text()
    fixture = fixture.replace('// PRODUCTION_COMPLETION', completion).replace('// PRODUCTION_EXTRA_PROPERTIES', extra).replace('// PRODUCTION_LIFECYCLE', lifecycle)
    main.write_text(fixture + '\n' + (Path(__file__).parent / 'wakeup.swift').read_text())
    subprocess.run(['xcrun', 'swiftc', '-I', str(work), '-L', str(work), '-lSwiftSignalKit', str(main), '-o', str(work / 'wakeup-tests')], env=environment, check=True)
    subprocess.run([str(work / 'wakeup-tests')], check=True)
