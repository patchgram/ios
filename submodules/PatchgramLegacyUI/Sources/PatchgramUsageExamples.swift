import Foundation
import TelegramCore

// The posts behind the settings' "Show example usage" icons and the Patchgram features channel.
// They used to be hardcoded t.me links; the Patchgram backend now serves them
// (GET PatchgramConst.API.usageExamplesSuffix, edited on the admin panel's Settings page), so a post can be replaced
// without shipping a build.
//
// The last answer is cached in UserDefaults and applied at launch, and the built-in defaults are
// the links the app shipped with, so a row always opens something even before the first fetch.
public final class PatchgramUsageExamples {
    public enum Link: String, CaseIterable {
        case calcmula
        case whisper
        case captionTemplate
        case chatLinks
        case featuresChannel

        fileprivate var defaultValue: String {
            switch self {
            case .calcmula:
                return "https://t.me/patchgramtips/3"
            case .whisper:
                return "https://t.me/patchgramtips/2"
            case .captionTemplate:
                return "https://t.me/patchgramtips/5"
            case .chatLinks:
                return "https://t.me/patchgramtips/6"
            case .featuresChannel:
                return "https://t.me/patchgramtips"
            }
        }
    }

    public static let shared = PatchgramUsageExamples()

    private let defaultsKey = "patchgram.usageExampleLinks"
    private let lock = NSLock()
    private var links: [Link: String] = [:]
    private var hasStarted = false

    private init() {
        if let stored = UserDefaults.standard.dictionary(forKey: self.defaultsKey) as? [String: String] {
            self.links = Self.sanitize(stored)
        }
    }

    private struct Response: Decodable {
        let links: [String: String]
    }

    public func link(_ link: Link) -> String {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.links[link] ?? link.defaultValue
    }

    /// The username a t.me/<username> link points at, for callers that open a channel by name.
    public func username(_ link: Link) -> String? {
        guard let url = URL(string: self.link(link)), let host = url.host?.lowercased(), host == "t.me" || host == "telegram.me" else {
            return nil
        }
        let components = url.path.split(separator: "/")
        guard components.count == 1 else {
            return nil
        }
        return String(components[0])
    }

    public func start() {
        if self.hasStarted {
            return
        }
        self.hasStarted = true
        self.fetch()
    }

    private static func sanitize(_ values: [String: String]) -> [Link: String] {
        var result: [Link: String] = [:]
        for link in Link.allCases {
            guard let value = values[link.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines), value.count <= 512, let url = URL(string: value), url.scheme?.lowercased() == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil else {
                continue
            }
            result[link] = value
        }
        return result
    }

    private func fetch() {
        guard let url = URL(string: PatchgramVerificationConfiguration.usageExamplesURLString), url.scheme?.lowercased() == "https" else {
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        request.httpMethod = "GET"
        if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
            for (name, value) in headers {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        let task = PatchgramEndpointSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self, let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200, let data, data.count <= 64 * 1024, let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
                return
            }
            let links = Self.sanitize(decoded.links)
            guard !links.isEmpty else {
                return
            }
            self.lock.lock()
            self.links = links
            self.lock.unlock()
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: links.map { ($0.key.rawValue, $0.value) }), forKey: self.defaultsKey)
        }
        task.resume()
    }
}
