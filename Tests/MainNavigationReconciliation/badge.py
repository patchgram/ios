from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root/'submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationBarImpl.swift').read_text()
a = source.index('    private func updateBadgeText(')
b = source.index('    private func updateLeftButton(', a)
update = source[a:b].replace('private func', 'func')
a = source.index('        self.backButtonNodeImpl.isHidden = self.hidesBackButton')
b = source.index('        self.validLayout =', a)
layout = source[a:b]
harness = '''import Foundation
final class Node { var text = ""; var isHidden = false; var manualAlpha: Double = 1 }
final class Probe {
    let badgeNode = Node()
    let backButtonNodeImpl = Node()
    let backButtonArrow = Node()
    var hidesBackButton = false
    func invalidateCalculatedLayout() {}
    func requestLayout() {}
''' + update + '''
    func layout() {
''' + layout + '''
    }
}
let probe = Probe()
probe.layout()
precondition(probe.badgeNode.isHidden, "empty badge must stay hidden after layout")
probe.hidesBackButton = true
probe.updateBadgeText(text: "42")
precondition(probe.badgeNode.isHidden, "badge update must respect hidden back button")
precondition(probe.backButtonNodeImpl.manualAlpha == 0, "badge contents reserve the back label even while hidden")
probe.hidesBackButton = false
probe.layout()
precondition(!probe.badgeNode.isHidden && probe.backButtonNodeImpl.manualAlpha == 0)
probe.updateBadgeText(text: nil)
probe.layout()
precondition(probe.badgeNode.isHidden && probe.backButtonNodeImpl.manualAlpha == 1)
probe.hidesBackButton = true
probe.updateBadgeText(text: "6")
probe.updateBadgeText(text: "")
probe.hidesBackButton = false
probe.layout()
precondition(probe.badgeNode.isHidden && probe.backButtonNodeImpl.manualAlpha == 1)
print("PASS: legacy badge empty/nonempty/hidden/update/reveal lifecycle")
'''
with tempfile.TemporaryDirectory(prefix='navigation-badge-lifecycle-') as directory:
    path = Path(directory)/'main.swift'; path.write_text(harness)
    subprocess.run(['xcrun','swift',str(path)],check=True)
