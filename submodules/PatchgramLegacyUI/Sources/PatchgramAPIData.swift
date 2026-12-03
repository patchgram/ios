import Foundation
import SwiftSignalKit
import TelegramCore

/// Fetches Patchgram API data using the same cancellable transport as Premium.
public func patchgramAPIData(url: String, headers: [String: String]? = nil) -> Signal<Data, EngineMediaResource.Fetch.Error> {
    return Signal { subscriber in
        guard let url = URL(string: url), url.scheme == "https" else {
            subscriber.putError(.generic)
            return EmptyDisposable
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        for (name, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
        let task = PatchgramEndpointSession.shared.dataTask(with: request) { data, response, error in
            if error == nil, let response = response as? HTTPURLResponse, response.statusCode == 200, let data {
                subscriber.putNext(data)
                subscriber.putCompletion()
            } else {
                subscriber.putError(.generic)
            }
        }
        task.resume()
        return ActionDisposable { task.cancel() }
    }
}
