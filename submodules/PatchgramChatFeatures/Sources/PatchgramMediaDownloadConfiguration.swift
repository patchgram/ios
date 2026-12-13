import Foundation
import TelegramCore

public enum PatchgramMediaDownloadConfiguration {
    // The Cobalt (https://github.com/imputnet/cobalt) instance links are downloaded through, and its
    // API key, from the build configuration's "patchgram" object. The key is a client-side
    // rate-limit credential, not a secret that could stay secret on a device; an empty one is not
    // sent (an instance that requires none).
    public static let apiURLString = PatchgramBuildConfiguration.downloaderURL
    static let apiKey = PatchgramBuildConfiguration.downloaderAPIKey
    static let userAgent = "Patchgram-iOS/1"

    public static var requestHeaders: [String: String] {
        var headers: [String: String] = [
            "User-Agent": self.userAgent
        ]
        if !self.apiKey.isEmpty {
            headers["Authorization"] = "Api-Key \(self.apiKey)"
        }
        return headers
    }
}
