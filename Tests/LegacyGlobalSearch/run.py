#!/usr/bin/env python3
"""Run the production header touch-routing code against a layered view fixture."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
path = root / 'submodules/TelegramUI/Components/ChatListHeaderComponent/Sources/ChatListNavigationBar.swift'
source = path.read_text()
start = source.index('            if point.y >= self.currentHeight {', source.index('override public func hitTest'))
end = source.index('\n        }', start)
routing = source[start:end]
fix_start = routing.index('            // Old Design hosts')
fix_end = routing.index('            for view in self.contentView.subviews.reversed()', fix_start)
fixture = r'''
import Foundation
import CoreGraphics
struct Event {}
enum PatchgramDesign { static var isLegacyDesignEnabled = true }
class View {
    let name: String
    var frame: CGRect
    var subviews: [View] = []
    var hidden = false
    var enabled = true
    var isUserInteractionEnabled: Bool { enabled }
    init(_ name: String, _ frame: CGRect) { self.name = name; self.frame = frame }
    func convert(_ point: CGPoint, to view: View) -> CGPoint {
        return CGPoint(x: point.x - view.frame.minX, y: point.y - view.frame.minY)
    }
    func hitTest(_ point: CGPoint, with event: Event?) -> View? {
        guard !hidden, enabled, CGRect(origin: .zero, size: frame.size).contains(point) else { return nil }
        for child in subviews.reversed() {
            if let result = child.hitTest(convert(point, to: child), with: event) { return result }
        }
        return self
    }
}
final class Header: View {
    let contentView = View("content", CGRect(x: 0, y: 0, width: 390, height: 140))
    var currentHeight: CGFloat = 140
    init() { super.init("header", CGRect(x: 0, y: 0, width: 390, height: 140)); subviews = [contentView] }
    override func hitTest(_ point: CGPoint, with event: Event?) -> View? {
__ROUTING__
    }
}
let header = Header()
let background = View("legacy background", CGRect(x: 0, y: 0, width: 390, height: 140))
header.contentView.subviews = [background]
let search = View("active search", CGRect(x: 0, y: 0, width: 390, height: 100))
let cancel = View("Cancel", CGRect(x: 310, y: 55, width: 65, height: 24))
let input = View("input", CGRect(x: 16, y: 50, width: 280, height: 36))
search.subviews = [input, cancel]
header.subviews.append(search)
for x: CGFloat in [312, 340, 373] {
    precondition(header.hitTest(CGPoint(x: x, y: 65), with: nil) === cancel, "Cancel is covered by the legacy content background")
}
precondition(header.hitTest(CGPoint(x: 50, y: 65), with: nil) === input)
precondition(header.hitTest(CGPoint(x: 50, y: 120), with: nil) === background)
precondition(header.hitTest(CGPoint(x: 50, y: 160), with: nil) == nil)
search.hidden = true
precondition(header.hitTest(CGPoint(x: 340, y: 65), with: nil) === background)
search.hidden = false
search.enabled = false
precondition(header.hitTest(CGPoint(x: 340, y: 65), with: nil) === background)
search.enabled = true
// Stock/New host search inside the normal content hierarchy; that route stays intact.
PatchgramDesign.isLegacyDesignEnabled = false
header.subviews = [header.contentView]
header.contentView.subviews.append(search)
precondition(header.hitTest(CGPoint(x: 340, y: 65), with: nil) === cancel)
precondition(header.hitTest(CGPoint(x: 50, y: 65), with: nil) === input)
print("PASS: legacy Cancel/input win over the header; hidden, disabled, outside and Stock/New routing preserved")
'''
with tempfile.TemporaryDirectory(prefix='legacy-global-search-') as folder:
    folder = Path(folder)
    for name, code, success in [('fixed', routing, True), ('old-order', routing[:fix_start] + routing[fix_end:], False)]:
        file = folder / 'main.swift'
        file.write_text(fixture.replace('__ROUTING__', code))
        binary = folder / name
        subprocess.run(['swiftc', str(file), '-o', str(binary)], check=True)
        result = subprocess.run([str(binary)], capture_output=True, text=True)
        assert (result.returncode == 0) == success, result.stdout + result.stderr
        if success: print(result.stdout.strip())
        else: print('PASS: removing the routing fix reproduces the covered Cancel regression')
subprocess.run(['swiftc', '-frontend', '-parse', str(path)], check=True)
