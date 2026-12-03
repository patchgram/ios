#!/usr/bin/env python3
"""Run actual editable-row separator/state and reveal factory logic at the UI boundary."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/ItemListUI/Sources/Items/ItemListEditableItem.swift').read_text()
node = (root / 'submodules/ItemListUI/Sources/ItemListRevealOptionsNode.swift').read_text()
legacy = (root / 'submodules/ItemListUI/Sources/ItemListRevealOptionsLegacyNode.swift').read_text().split('public final class ItemListRevealOptionsLegacyNode:', 1)[1]

def method(text, signature):
    start = text.index(signature)
    opening = text.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[opening + 1:end - 1]

handler = source[source.index('    func handleRevealGesture('):source.index('    private func cancelRevealContextGestures(')]
ended = handler[handler.index('        case .ended, .cancelled:'):handler.index('        default:')]
initial = handler[handler.index('            let atClosedPosition'):handler.index('            if !self.isRevealOptionsActive')]
gift = (root / 'submodules/TelegramUI/Components/Gifts/GiftStoreScreen/Sources/GiftStoreScreen.swift').read_text()
fixture = (Path(__file__).parent / 'main.swift').read_text()
for key, body in {
    'END_GESTURE': ended,
    'INITIAL_STATE': initial,
    'BASE_COMMIT_POLICY': method(source, 'open func allowsRevealOptionSelectionOnFullSwipe('),
    'GIFT_COMMIT_POLICY': method(gift, 'override func allowsRevealOptionSelectionOnFullSwipe('),
    'SEPARATORS': method(source, 'private func updateRevealOptionsSeparatorVisibility()'),
    'NEXT_STATE': method(source, 'private func updateNextRevealOptionsActive('),
    'SETUP': method(source, '@discardableResult private func setupRevealNode('),
    'FACTORY': method(node, 'public static func make('),
    'LEGACY_MEASURE': method(legacy, 'override public func calculateSizeThatFits('),
    'LEGACY_PARAMETERS': method(legacy, 'override func motionParameters('),
    'LEGACY_RENDER': method(legacy, 'override func render('),
    'LEGACY_HIT': method(legacy, 'override func containsActionPoint('),
    'LEGACY_LAYOUT': method(legacy, 'private func updateNodesLayout('),
    'MOTION': (root / 'submodules/ItemListUI/Sources/ItemListRevealMotion.swift').read_text(),
    'UI_STUBS': (Path(__file__).parent / 'motion.swift').read_text(),
}.items():
    fixture = fixture.replace('// ' + key, body)
with tempfile.TemporaryDirectory(prefix='legacy-item-reveal-') as directory:
    swift = Path(directory) / 'main.swift'
    swift.write_text(fixture)
    binary = Path(directory) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(swift), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
