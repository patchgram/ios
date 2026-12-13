import Foundation
import PatchgramLegacyUI
import SwiftSignalKit
import TelegramCore

// Decodes the hidden-gifts list (PatchgramConst.API.hiddenGiftsSuffix). Gift and emoji ids are Telegram document ids that exceed
// 2^53, so the backend serves them as JSON strings; we tolerate both string and integer.
private struct PatchgramHiddenGiftsResponse: Decodable {
    fileprivate struct Item: Decodable {
        let giftId: Int64
        let emojiId: Int64
        let price: Int64

        private enum CodingKeys: String, CodingKey {
            case giftId
            case emojiId
            case price
        }

        private static func decodeBigId(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Int64 {
            if let value = try? container.decode(Int64.self, forKey: key) {
                return value
            }
            let value = try container.decode(String.self, forKey: key)
            guard let id = Int64(value) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Invalid id")
            }
            return id
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.giftId = try Item.decodeBigId(container, .giftId)
            self.emojiId = try Item.decodeBigId(container, .emojiId)
            if let value = try? container.decode(Int64.self, forKey: .price) {
                self.price = value
            } else if let value = try? container.decode(String.self, forKey: .price), let parsed = Int64(value) {
                self.price = parsed
            } else {
                self.price = 0
            }
        }
    }

    fileprivate let enabled: Bool
    fileprivate let gifts: [Item]

    private enum CodingKeys: String, CodingKey {
        case enabled
        case gifts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Older servers return only gifts; an explicit disabled flag always wins.
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.gifts = self.enabled ? try container.decode([Item].self, forKey: .gifts) : []
    }
}

// Keeps the locally cached hidden-gifts list (PatchgramHiddenGiftsConfiguration) fresh by
// polling the backend every minute. Lists are session-only so revocation cannot be
// bypassed by an old persisted cache. A failed refresh disables injection until recovery.
public final class PatchgramHiddenGiftsSync {
    // The configuration is app-wide, so use one ordered poller across all accounts.
    private static let pollingDisposable: Disposable = {
        let apiHeaders = PatchgramHiddenGiftsConfiguration.apiRequestHeaders
        let configuredUrl = PatchgramHiddenGiftsConfiguration.hiddenGiftsURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuredUrl.isEmpty,
              let url = URL(string: configuredUrl),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            return EmptyDisposable
        }

        let fetchOnce = patchgramAPIData(url: url.absoluteString, headers: apiHeaders)
        |> `catch` { _ -> Signal<Data, NoError> in
            return .single(Data())
        }
        |> map { data -> PatchgramHiddenGiftsResponse? in
            guard data.count <= 1 * 1024 * 1024 else {
                return nil
            }
            return try? JSONDecoder().decode(PatchgramHiddenGiftsResponse.self, from: data)
        }
        |> deliverOnMainQueue
        |> mapToSignal { response -> Signal<Never, NoError> in
            guard let response else {
                PatchgramHiddenGiftsConfiguration.update(enabled: false, gifts: [])
                return .complete()
            }
            let items = response.gifts.map {
                PatchgramHiddenGiftItem(giftId: $0.giftId, emojiId: $0.emojiId, price: $0.price)
            }
            PatchgramHiddenGiftsConfiguration.update(enabled: response.enabled, gifts: items)
            return .complete()
        }

        let poll = fetchOnce
        |> then(
            Signal<Never, NoError>.complete()
            |> suspendAwareDelay(60.0, queue: Queue.concurrentDefaultQueue())
        )

        return (poll |> restart).start()
    }()

    public init(engine: TelegramEngine) {
        _ = Self.pollingDisposable
    }
}
