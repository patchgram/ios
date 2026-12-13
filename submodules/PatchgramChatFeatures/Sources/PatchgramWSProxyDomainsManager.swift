import Foundation
import TelegramCore
import PatchgramLegacyUI

// Fetches the WS-proxy Cloudflare domain list from the Patchgram backend (PatchgramConst.API.proxyDomainsSuffix) and
// pushes it into `PatchgramRuntime.wsProxyCloudflareDomains`, so a domain that stops working can be
// swapped from the bot admin panel without shipping a new build.
//
// The last successful list is cached in UserDefaults and re-applied synchronously at launch, so the
// transport uses the most recent known-good domains immediately — before the network fetch completes,
// and even while Telegram (and this fetch) are blocked. If nothing is cached yet, the built-in
// defaults baked into `PatchgramRuntime` are used.
public final class PatchgramWSProxyDomainsManager {
    public static let shared = PatchgramWSProxyDomainsManager()

    private let defaultsKey = "patchgram.wsProxyCloudflareDomains"
    private let maxDomains = 64
    private var hasStarted = false

    private init() {
    }

    private struct Response: Decodable {
        let domains: [String]
    }

    public func start() {
        if self.hasStarted {
            return
        }
        self.hasStarted = true

        // Apply the cached list first so early connections use the last known-good domains.
        if let cached = self.cachedDomains(), !cached.isEmpty {
            PatchgramRuntime.wsProxyCloudflareDomains = cached
        }
        self.fetch()
    }

    private func cachedDomains() -> [String]? {
        guard let stored = UserDefaults.standard.array(forKey: self.defaultsKey) as? [String] else {
            return nil
        }
        return self.sanitize(stored)
    }

    private func sanitize(_ domains: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in domains {
            let candidate = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard PatchgramWSProxyDomainsManager.isValidDomain(candidate), !seen.contains(candidate) else {
                continue
            }
            seen.insert(candidate)
            result.append(candidate)
            if result.count >= self.maxDomains {
                break
            }
        }
        return result
    }

    private static func isValidDomain(_ value: String) -> Bool {
        guard value.count >= 4, value.count <= 253 else {
            return false
        }
        guard value.range(of: "^([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", options: .regularExpression) != nil else {
            return false
        }
        return true
    }

    private func fetch() {
        let urlString = PatchgramVerificationConfiguration.proxyDomainsURLString
        guard let url = URL(string: urlString), url.scheme?.lowercased() == "https" else {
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
            guard let self else {
                return
            }
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                return
            }
            guard let data, data.count <= 256 * 1024 else {
                return
            }
            guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
                return
            }
            let domains = self.sanitize(decoded.domains)
            guard !domains.isEmpty else {
                return
            }
            UserDefaults.standard.set(domains, forKey: self.defaultsKey)
            PatchgramRuntime.wsProxyCloudflareDomains = domains
        }
        task.resume()
    }
}
