import Foundation
import SwiftSignalKit

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}
var refreshes = 0
let disposable = PatchgramRuntime.interfaceRefreshVersion.start(next: { _ in refreshes += 1 })
defer { disposable.dispose() }
func drain() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
expect(!PatchgramRuntime.compactChatList, "Compact mode must default to off")
let initial = refreshes
PatchgramRuntime.compactChatList = true
drain()
expect(PatchgramRuntime.compactChatList, "Rows must read the new value immediately")
expect(refreshes == initial + 1, "Changing geometry must invalidate existing list entries")
for _ in 0..<100 { PatchgramRuntime.compactChatList = true }
drain()
expect(refreshes == initial + 1, "Settings reloads must not repeatedly recreate the theme")
PatchgramRuntime.compactChatList = false
drain()
expect(refreshes == initial + 2, "Disabling compact mode must also relayout existing rows")
print("Live compact-mode updates and duplicate-refresh suppression passed")
