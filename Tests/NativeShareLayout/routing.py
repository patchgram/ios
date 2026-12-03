"""Exercise the production share dispatch guard against the three appearance modes."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Sources/SharedAccountContext.swift').read_text()
start = source.index('    public func makeShareScreen(')
start = source.index('        if ', start)
condition = source[start:source.index('{', start)]
fixture = '''import Foundation
struct Params { let immediateExternalShare: Bool }
enum PatchgramDesign { static var isLegacyDesignEnabled = false }
enum PatchgramProfileDesign {
    enum Part { case shareSheet }
    static var enabled = false
    static func isEnabled(_ part: Part) -> Bool { enabled && !PatchgramDesign.isLegacyDesignEnabled }
}
func usesCustomController(_ immediate: Bool) -> Bool {
    let params = Params(immediateExternalShare: immediate)
    CONDITION { return true }
    return false
}
for legacy in [false, true] {
    for enabled in [false, true] {
        PatchgramDesign.isLegacyDesignEnabled = legacy
        PatchgramProfileDesign.enabled = enabled
        precondition(usesCustomController(false) == (legacy || enabled), "share appearance bypassed selected renderer")
        precondition(usesCustomController(true), "immediate external share must retain controller")
    }
}
print("PASS: stock, new, old and immediate-external share dispatch")
'''.replace('CONDITION', condition)
with tempfile.TemporaryDirectory(prefix='share-routing-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
