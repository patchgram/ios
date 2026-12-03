import Foundation
import SwiftSignalKit
import TelegramCore
import PatchgramSounds

// Keeps the soundpad's curated pack in step with the backend on an hourly tick. The catalog JSON
// is fetched unconditionally (it is tiny, and having it cached makes the screens fill instantly);
// the audio binaries download only while the feature is on. The soundpad screens additionally run
// the same fetch-and-stage on open, so this loop is the background freshener, not the only path.
public final class PatchgramSoundpadSync {
    private let disposable: Disposable

    public init(engine: TelegramEngine) {
        let fetchOnce: Signal<Never, NoError> = Signal { subscriber in
            PatchgramSoundpadCatalogStore.fetchAndStage(engine: engine, downloadFiles: PatchgramRuntime.soundpad, completion: { _ in
                subscriber.putCompletion()
            })
            return EmptyDisposable
        }

        let poll = fetchOnce
        |> then(
            Signal<Never, NoError>.complete()
            |> suspendAwareDelay(60.0 * 60.0, queue: Queue.concurrentDefaultQueue())
        )

        self.disposable = (poll |> restart).start()
    }

    deinit {
        self.disposable.dispose()
    }
}
