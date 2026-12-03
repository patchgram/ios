import Foundation
import TelegramCore

public enum PatchgramMediaDownloadConfiguration {
    // A Cobalt (https://github.com/imputnet/cobalt) instance the Downloader talks to. Placeholder
    // values: point `apiURLString` at your own instance and set `apiKey` to its API key (or leave
    // it empty for an instance that does not require one).
    public static let apiURLString = "https://downloader.example.net/"
    static let apiKey = ""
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
