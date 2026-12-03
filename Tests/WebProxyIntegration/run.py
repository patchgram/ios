#!/usr/bin/env python3
"""Run upstream protocol/path suites and fork recovery tests without live proxy credentials."""
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TRANSPORT = ROOT / 'submodules/WebProxyTransport'

# Cross-module invariants complement the executable production protocol/recovery tests.
shared = (ROOT / 'submodules/TelegramUI/Sources/SharedAccountContext.swift').read_text()
network = (ROOT / 'submodules/TelegramCore/Sources/Network/Network.swift').read_text()
account = (ROOT / 'submodules/TelegramCore/Sources/Account/Account.swift').read_text()
assert 'import WebProxyTransport' in shared
assert 'import WebProxyBridge' not in shared
assert 'patchgramInstallWebProxyCarrier' not in shared
assert '.activate(host:' not in shared
assert 'setPatchgramWebProxyEnabled' not in shared + network
assert 'WebProxyTransport.shared.setViewHost(webProxyCarrierHost)' in shared
assert account.count('filter { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) != nil }') == 2
assert 'WebProxyTransport.shared.makeConnectionInterface' in network
assert 'self.mainSession.setPaused(!self.keepConnectionValue)' in network
transport = (TRANSPORT / 'Sources/WebProxyTransport.swift').read_text()
recover = transport.split('public func recoverConnection() {', 1)[1].split('public func setViewHost', 1)[0]
assert recover.index('!self.demand.isEmpty') < recover.index('self.stopCarrier') < recover.index('self.updateCarrierActivation()')
print('PASS: single upstream transport, view host, record guards and demand-owned recovery wiring', flush=True)

with tempfile.TemporaryDirectory(prefix='patchgram-webproxy-tests-') as temporary:
    work = Path(temporary)
    source_dir = work / 'Sources/WebProxyTransport'
    test_dir = work / 'Tests/WebProxyTransportTests'
    source_dir.mkdir(parents=True)
    test_dir.mkdir(parents=True)
    for filename in ['WebProxyConfiguration.swift', 'WebProxyControlMessage.swift', 'WebProxyFrame.swift',
                     'WebProxyDemandSet.swift', 'WebProxySendBatcher.swift', 'WebProxyRecoveryState.swift']:
        shutil.copy2(TRANSPORT / 'Sources' / filename, source_dir / filename)
    for filename in ['WebProxyTransportTests.swift', 'WebProxyDemandSetTests.swift', 'WebProxySendBatcherTests.swift']:
        shutil.copy2(TRANSPORT / 'Tests' / filename, test_dir / filename)
    shutil.copy2(HERE / 'RecoveryTests.swift', test_dir / 'RecoveryTests.swift')
    (work / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "WebProxyIntegration", platforms: [.macOS(.v13)], targets: [
    .target(name: "WebProxyTransport"),
    .testTarget(name: "WebProxyTransportTests", dependencies: ["WebProxyTransport"])
])
''')
    subprocess.run(['swift', 'test', '--package-path', str(work)], check=True, timeout=180)
