import Foundation
import SwiftSignalKit

/// The files of the custom emoji a message menu's reaction bar shows. The menu opens only once they have answered, so they
/// must not wait for the server: what is stored is used, and the rest is asked for and stored for the next menu.
///
/// Only the first menu of this run that misses an emoji gives the server a moment (`firstWait`), so that a chat's own
/// reactions appear at once on a normal connection. An emoji the server does not return is missing every time, and must not
/// delay every menu.
func reactionMenuFiles<File>(
    fileIds: [Int64],
    requested: Atomic<Set<Int64>>,
    firstWait: Double = 0.3,
    local: @escaping ([Int64]) -> Signal<[Int64: File], NoError>,
    remote: @escaping ([Int64]) -> Signal<[Int64: File], NoError>
) -> Signal<[Int64: File], NoError> {
    if fileIds.isEmpty {
        return .single([:])
    }
    return local(fileIds)
    |> take(1)
    |> mapToSignal { stored -> Signal<[Int64: File], NoError> in
        let missing = Set(fileIds).subtracting(stored.keys)
        if missing.isEmpty {
            return .single(stored)
        }
        var isFirst = false
        let _ = requested.modify { current in
            isFirst = !missing.isSubset(of: current)
            return current.union(missing)
        }
        // Not tied to the menu: it goes on when the menu has opened without it.
        let loaded = Signal<[Int64: File], NoError> { subscriber in
            let _ = (remote(Array(missing))
            |> take(1)).startStandalone(next: { files in
                subscriber.putNext(stored.merging(files, uniquingKeysWith: { _, new in new }))
            }, completed: {
                subscriber.putCompletion()
            })
            return EmptyDisposable
        }
        if !isFirst {
            let _ = loaded.startStandalone()
            return .single(stored)
        }
        return loaded
        |> timeout(firstWait, queue: Queue.concurrentDefaultQueue(), alternate: .single(stored))
    }
}
