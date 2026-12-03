import Foundation
import PatchgramLegacyUI
import SwiftSignalKit
import TelegramCore

// Keeps this account's granted Redo models (PatchgramRedoModelStore) fresh: grants are made and
// revoked from the admin panel, so the list is polled every ten minutes, mirroring
// PatchgramNotificationSoundsSync. Only the recipes of granted models are downloaded, and only
// when they change.
public final class PatchgramRedoModelsSync {
    private let disposable: Disposable

    public init(accountId: Int64) {
        let refresh = Signal<Never, NoError> { subscriber in
            PatchgramRedoModelStore.refresh(accountId: accountId, completion: { _ in
                subscriber.putCompletion()
            })
            return EmptyDisposable
        }
        let poll = refresh
        |> then(
            Signal<Never, NoError>.complete()
            |> suspendAwareDelay(10.0 * 60.0, queue: Queue.concurrentDefaultQueue())
        )
        self.disposable = (poll |> restart).start()
    }

    deinit {
        self.disposable.dispose()
    }
}
