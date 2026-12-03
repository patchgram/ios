#!/usr/bin/env python3
"""Regression for overlapping top-peer categories in inline-bot sync."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Peers/RecentPeers.swift').read_text()
start = source.index('let sortedPeersWithRating =')
end = source.index('\n                })', start) + len('\n                })')
transform = source[start:end]
harness = '''
import Foundation
typealias PeerId = Int64
struct RecentPeerItem { let rating: Double }
struct RecentPeerItemId { let rawValue: Int64; init(_ id: PeerId) { rawValue = id } }
struct CodableEntry {
    let item: RecentPeerItem
    init?(_ item: RecentPeerItem) { self.item = item }
}
struct OrderedItemListEntry { let id: Int64; let contents: CodableEntry }
enum Namespaces { enum OrderedItemList { static let CloudRecentInlineBots: Int32 = 1 } }
final class Transaction {
    var items: [OrderedItemListEntry] = []
    func replaceOrderedItemListItems(collectionId: Int32, items: [OrderedItemListEntry]) { self.items = items }
}
func sync(_ peersWithRating: [(PeerId, Double)]) -> [OrderedItemListEntry] {
    let transaction = Transaction()
''' + transform + '''
    return transaction.items
}
let overlapping = sync([(100, 1.0), (200, 5.0), (100, 3.0), (200, 2.0)])
assert(overlapping.map { $0.id } == [200, 100], "Overlapping categories must produce unique IDs in rating order")
assert(overlapping.map { $0.contents.item.rating } == [5.0, 3.0], "Keep highest rating for each bot")
let unique = sync([(300, 1.0), (400, 2.0)])
assert(unique.map { $0.id } == [400, 300], "Keep distinct bots sorted")
assert(sync([]).isEmpty, "Empty response remains empty")
print("Recent inline bots: overlapping categories, maximum ratings, unique peers and empty list passed")
'''
with tempfile.TemporaryDirectory(prefix='patchgram-inline-bots-') as temp:
    path = Path(temp)
    (path / 'main.swift').write_text(harness)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'tests')], check=True)
    subprocess.run([str(path / 'tests')], check=True)
