import Foundation

/// Returns the visible website address without Telegram's launch credentials.
func webAppPageLink(currentUrl: URL?, requestedUrl: URL?) -> String? {
    func isLaunchParameter(_ item: String) -> Bool {
        let encodedName = String(item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let name = encodedName.removingPercentEncoding ?? encodedName
        return name.lowercased().hasPrefix("tgwebapp")
    }

    func removingLaunchParameters(_ value: String) -> String? {
        let result = value.components(separatedBy: "&").filter { !isLaunchParameter($0) }.joined(separator: "&")
        return result.isEmpty ? nil : result
    }

    for url in [currentUrl, requestedUrl].compactMap({ $0 }) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            continue
        }
        components.user = nil
        components.password = nil
        if let query = components.percentEncodedQuery {
            components.percentEncodedQuery = removingLaunchParameters(query)
        }
        if let fragment = components.percentEncodedFragment {
            if let separator = fragment.firstIndex(of: "?"), !String(fragment[..<separator]).components(separatedBy: "&").contains(where: isLaunchParameter) {
                let route = String(fragment[..<separator])
                let parameters = String(fragment[fragment.index(after: separator)...])
                if let parameters = removingLaunchParameters(parameters) {
                    components.percentEncodedFragment = route + "?" + parameters
                } else {
                    components.percentEncodedFragment = route.isEmpty ? nil : route
                }
            } else {
                components.percentEncodedFragment = removingLaunchParameters(fragment)
            }
        }
        if let result = components.url?.absoluteString {
            return result
        }
    }
    return nil
}
