from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/PatchgramChatFeatures/Sources/PatchgramLinkDownloadManager.swift').read_text()
matcher = source[source.index('    public static func matchLinkOnlyMessage('):source.index('    public static func captionExceedsLimit(')]
host = source[source.index('private func patchgramHost('):source.index('private func patchgramIsCobaltURL(')]
leading = source[source.index('private func patchgramValidatedHTTPSURL('):source.index('// Source is a text-link')]
paths = source[source.index('private func patchgramTikTokPathItemId('):source.index('private func patchgramTikTokPathUsername(')]
enqueue = (root / 'submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift').read_text()
enqueue = enqueue[enqueue.index('public enum EnqueueMessage {'):enqueue.index('    fileprivate func ', enqueue.index('public enum EnqueueMessage {'))] + '}\n'
with tempfile.TemporaryDirectory(prefix='tiktok-profile-links-') as directory:
    directory = Path(directory)
    production = directory / 'Production.swift'
    production.write_text('import Foundation\n' + enqueue + '\nenum PatchgramLinkDownloadManager {\n' + matcher + '}\n' + (host + leading + paths).replace('private func ', 'func '))
    subprocess.run(['swiftc', str(root / 'Tests/PatchgramLinkDownloads/Stubs.swift'), str(production), str(Path(__file__).with_name('main.swift')), '-o', str(directory / 'checks')], check=True)
    subprocess.run([str(directory / 'checks')], check=True)
