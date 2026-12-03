#!/usr/bin/env python3
"""Execute production tab layout geometry with portable CoreGraphics stand-ins."""
from pathlib import Path
import re
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/TabBarLayout/Sources/TabBarItemsLayout.swift').read_text()
source = source[:source.index('/// The lens\'s selection rect')]
source = source.replace('import UIKit\n', '').replace('import Display\n', '').replace('public struct TabBarItemsLayout: Equatable', 'public struct TabBarItemsLayout')
avatar_source = (root / 'submodules/TelegramUI/Components/Chat/ChatAvatarNavigationNode/Sources/ChatAvatarNavigationNode.swift').read_text()
start = avatar_source.index('    private func updateAvatarLayout()')
end = avatar_source.index('    public func onLayout()', start)
avatar_methods = avatar_source[start:end].replace('override public func calculateSizeThatFits', 'public func calculateSizeThatFits')
host_source = (root / 'submodules/Display/Source/ViewController.swift').read_text()
# Execute the host's actual orientation expression with compact/regular layouts. The host must
# use screen geometry, not its short, always-wide navigation-bar bounds.
assert 'let legacyBarIsLandscape = layout.size.width > layout.size.height && layout.metrics.widthClass != .regular' in host_source
assert 'isLandscape: legacyBarIsLandscape' in host_source
chat_source = (root / 'submodules/TelegramUI/Sources/ChatController.swift').read_text()
expansion_start = chat_source.index('override public func navigationExpansionSource(')
assert 'guard !PatchgramDesign.isLegacyDesignEnabled else { return nil }' in chat_source[expansion_start:expansion_start + 500]
transition_source = (root / 'submodules/Display/Source/NavigationTransitionCoordinator.swift').read_text()
start = transition_source.index('    private func updateLegacyBarTransition(')
end = transition_source.index('    // The glass design slides', start)
transition_method = transition_source[start:end]
orientation = re.search(r'let legacyBarIsLandscape = (.+)', host_source).group(1)
harness = '''import Foundation
import CoreGraphics
func floorToScreenPixels(_ value: CGFloat) -> CGFloat { floor(value * 3.0) / 3.0 }
''' + source + '''
for compact in [false, true] {
    for count in [1, 2, 3, 4, 5] {
        let layout = tabBarItemsLayout(axis: .horizontal, isCompact: compact, unboundItemWidths: Array(repeating: 44.0, count: count), availableLength: 390.0, fillAvailableLength: true)
        precondition(abs(layout.size.width - 390.0) < 1.8, "wide width depends on labels, count=\\(count), compact=\\(compact): \\(layout.size.width)")
        precondition(layout.size.height == (compact ? 48.0 : 64.0))
        precondition(layout.itemFrames.count == count)
        precondition(layout.itemFrames.first!.minX == 4.0)
        precondition(abs(layout.itemFrames.last!.maxX - (layout.size.width - 4.0)) < 0.001)
    }
}
let narrow = tabBarItemsLayout(axis: .horizontal, isCompact: true, unboundItemWidths: [44,44,44], availableLength: 390)
precondition(narrow.size.width == 176)
let vertical = tabBarItemsLayout(axis: .vertical, isCompact: true, unboundItemWidths: [44,44,44], availableLength: 390, fillAvailableLength: true)
precondition(vertical.size == CGSize(width: 48, height: 176))
print("PASS: 12 production tab-layout policies (wide/labels/axis)")
''' + '''
enum PatchgramDesign { static var isLegacyDesignEnabled = false }
enum PatchgramProfileDesign { enum Part { case chatAvatar }; static var enabled = false; static func isEnabled(_ part: Part) -> Bool { enabled } }
class Node {
    var frame: CGRect = .zero
    var bounds: CGRect { CGRect(origin: .zero, size: self.frame.size) }
}
final class AvatarProbe {
    let containerNode = Node()
    let avatarNode = Node()
''' + avatar_methods + '''
    func layout() { self.updateAvatarLayout() }
}
let probe = AvatarProbe()
for legacy in [false, true] {
    PatchgramDesign.isLegacyDesignEnabled = legacy
    for custom in [false, true] {
        PatchgramProfileDesign.enabled = custom
        probe.layout()
        let size = probe.calculateSizeThatFits(CGSize(width: 100, height: 44))
        if legacy {
            precondition(size == CGSize(width: 37, height: 37))
            precondition(probe.containerNode.frame == CGRect(x: 10, y: 1, width: 37, height: 37))
            precondition(probe.avatarNode.frame == CGRect(x: 0, y: 0, width: 37, height: 37))
        } else {
            precondition(size == CGSize(width: 44, height: 44))
            precondition(probe.avatarNode.frame == CGRect(x: custom ? 0 : 3, y: custom ? 0 : 3, width: custom ? 44 : 38, height: custom ? 44 : 38))
        }
    }
}
print("PASS: 4 actual avatar layout combinations against release-12.0 and modern design")
enum WidthClass { case compact, regular }
struct Metrics { var widthClass: WidthClass }
struct Layout { var size: CGSize; var metrics: Metrics }
func legacyLandscape(_ layout: Layout) -> Bool {
    return ''' + orientation + '''
}
// The same bar dimensions occur on a portrait phone and a regular-width iPad: neither
// receives the classic 16pt landscape item spacer. A landscape phone still does.
for (size, widthClass, expected) in [(CGSize(width: 428, height: 926), WidthClass.compact, false), (CGSize(width: 926, height: 428), .compact, true), (CGSize(width: 1024, height: 768), .regular, false)] {
    let landscape = legacyLandscape(Layout(size: size, metrics: Metrics(widthClass: widthClass)))
    precondition(landscape == expected)
    let itemWidth: CGFloat = 37 + (landscape ? 16 : 0)
    let avatarX = size.width - 16 - itemWidth + 10
    precondition(size.width - (avatarX + 37) == (expected ? 22 : 6))
}
print("PASS: screen-derived legacy orientation and release-12.0 avatar right-edge placement")

enum ContainedViewLayoutTransition { case immediate }
enum Direction { case Push, Pop }
final class Container { var bounds = CGRect(x: 0, y: 0, width: 428, height: 926); func addSubnode(_ node: CustomTransition) { node.supernode = self } }
final class CustomTransition {
    var supernode: Container?
    var frame = CGRect.zero
    var fractions: [CGFloat] = []
    func update(containerSize: CGSize, fraction: CGFloat, transition: ContainedViewLayoutTransition) { fractions.append(fraction) }
}
final class TransitionProbe {
    var customTransitionNode: CustomTransition? = CustomTransition()
    var transition = Direction.Push
    var progress: CGFloat = 0
    var container = Container()
    var updates = 0
    func updateNavigationBarTransition(transition: ContainedViewLayoutTransition) { updates += 1 }
''' + transition_method + '''
    func update() { self.updateLegacyBarTransition(transition: .immediate) }
}
let transition = TransitionProbe()
PatchgramDesign.isLegacyDesignEnabled = false
transition.update()
precondition(transition.updates == 0 && transition.customTransitionNode!.fractions.isEmpty)
PatchgramDesign.isLegacyDesignEnabled = true
for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
    transition.progress = progress
    transition.transition = .Push
    transition.update()
    precondition(transition.customTransitionNode!.fractions.last == 1 - progress)
    transition.transition = .Pop
    transition.update()
    precondition(transition.customTransitionNode!.fractions.last == progress)
}
print("PASS: old avatar/profile transition runs in both directions, modern excluded")
'''
with tempfile.TemporaryDirectory(prefix='patchgram-navigation-layout-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(harness)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], check=True)
    subprocess.run([str(path / 'test')], check=True)
