import Foundation
import PatchgramLegacyUI
import SwiftSignalKit
import TelegramCore
import PatchgramSounds

// Keeps the cached notification-sound catalog (PatchgramNotificationSoundCatalogStore) fresh by
// polling the backend hourly, mirroring PatchgramHiddenGiftsSync. Only the metadata is synced —
// the audio binaries are small and downloaded lazily from the picker, so a catalog update costs
// one tiny JSON fetch.
public final class PatchgramNotificationSoundsSync {
    private let disposable: Disposable

    public init(engine: TelegramEngine) {
        let apiHeaders = PatchgramNotificationSoundCatalogStore.apiRequestHeaders
        let configuredUrl = PatchgramNotificationSoundCatalogStore.catalogURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuredUrl.isEmpty,
              let url = URL(string: configuredUrl),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            self.disposable = EmptyDisposable
            return
        }

        let fetchOnce = patchgramAPIData(url: url.absoluteString, headers: apiHeaders)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .complete()
        }
        |> map { data -> PatchgramNotificationSoundCatalog? in
            guard data.count <= 1 * 1024 * 1024 else {
                return nil
            }
            return try? JSONDecoder().decode(PatchgramNotificationSoundCatalog.self, from: data)
        }
        |> mapToSignal { catalog -> Signal<Never, NoError> in
            if let catalog {
                PatchgramNotificationSoundCatalogStore.updateCached(catalog)
            }
            return .complete()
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
