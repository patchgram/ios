import Foundation
import UrlEscaping

private let whitelistedHosts: Set<String> = Set([
    "t.me",
    "telegram.me",
    "telegra.ph",
    "telesco.pe",
    "fragment.com"
])

public func isConcealedUrlWhitelisted(_ url: URL) -> Bool {
    if var host = url.host?.lowercased() {
        let www = "www."
        if host.hasPrefix(www) {
            host.removeFirst(www.count)
        }
        if whitelistedHosts.contains(host) {
            return true
        }
    }
    if let host = url.host?.lowercased(), host == "telegram.org" {
        let whitelistedNativePrefixes: Set<String> = Set([
            "/blog/",
            "/tour/"
        ])

        for nativePrefix in whitelistedNativePrefixes {
            if url.path.starts(with: nativePrefix) {
                return true
            }
        }
    }
    return false
}

/// `url` with the `http://` the external-URL opener (`openExternalUrlImpl`) supplies when it has no scheme.
private func externalUrlStringWithScheme(_ url: String) -> String {
    if !url.contains("://") && !url.hasPrefix("mailto:") {
        return "http://" + url
    }
    return url
}

/// The address the external-URL opener parses `url` into.
public func canonicalExternalUrl(from url: String) -> URL? {
    let urlWithScheme = externalUrlStringWithScheme(url)
    if let parsed = URL(string: urlWithScheme) {
        return parsed
    } else if let encoded = (urlWithScheme as NSString).addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) {
        return URL(string: encoded)
    }
    return nil
}

/// Every character that may appear in a URL, unencoded.
private let urlCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%")

/// The address the external-URL opener makes of `url` when that address has a login part
/// (`user[:password]@`) in front of its host, otherwise nil.
///
/// A shared link has no use for one, and what precedes the `@` is what a reader takes for the
/// destination: in `https://telegram.org∕test∕@evil.org` the `∕` (U+2215) are not slashes, so the
/// authority runs on to the `@`, `telegram.org∕test∕` is the user name and the link opens evil.org.
/// Opening such a link is confirmed with a prompt showing `urlRemovingLoginPart` of it.
///
/// The scheme is supplied and the address parsed exactly as in `canonicalExternalUrl`, so whenever
/// the opener's address has a login part, this reports it. Where Foundation rejects the address
/// (before iOS 17 it rejects every character invalid in a URL, non-ASCII ones included, which later
/// versions encode), the opener's fallback encoding loses the authority altogether; the check then
/// encodes the invalid characters as later versions do and judges that, which can only add a prompt.
///
/// `tel:` and `calshow:` links leave the opener before it parses anything, and `mailto:` ones after,
/// so they are never reported; the prefixes are matched exactly as the opener matches them.
///
/// This stays out of `parseUrl`'s `concealed`, which also titles shared-link lists with the whole
/// address instead of the host, the one part of such a link that is true.
public func externalUrlWithLoginPart(_ url: String) -> URL? {
    let lowercasedUrl = url.lowercased()
    if lowercasedUrl.hasPrefix("tel:") || lowercasedUrl.hasPrefix("calshow:") {
        return nil
    }
    let urlWithScheme = externalUrlStringWithScheme(url)
    var parsedUrlValue = URL(string: urlWithScheme)
    if parsedUrlValue == nil, let encoded = urlWithScheme.addingPercentEncoding(withAllowedCharacters: urlCharacters) {
        parsedUrlValue = URL(string: encoded)
    }
    guard let parsedUrl = parsedUrlValue, parsedUrl.scheme != "mailto" else {
        return nil
    }
    if parsedUrl.user == nil && parsedUrl.password == nil {
        return nil
    }
    return parsedUrl
}

/// `url` without its login part, which is the address it really opens.
public func urlRemovingLoginPart(_ url: URL) -> URL {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return url
    }
    components.user = nil
    components.password = nil
    return components.url ?? url
}

/// What a menu or prompt naming `url` shows when a login part hides the host it opens: the address without the
/// login part (see `externalUrlWithLoginPart`). Nil for any other link, which keeps its usual text.
public func displayUrlRevealingLoginPart(_ url: String) -> String? {
    return externalUrlWithLoginPart(url).map { urlRemovingLoginPart($0).absoluteString }
}

/// Login-part links the user has accepted from a prompt that showed `urlRemovingLoginPart` of them.
/// Every such link leaves through the external-URL opener, which would otherwise ask a second time.
/// An entry is consumed by the first open of the same address, or lapses after a minute: a prompt whose
/// link then leaves another way (the "Open in Browser" menu opens it directly) never consumes it.
private final class LoginPartConfirmations: @unchecked Sendable {
    private static let lifetime: CFAbsoluteTime = 60.0

    private let lock = NSLock()
    private var acceptedAt: [String: CFAbsoluteTime] = [:]

    func note(_ url: URL) {
        let timestamp = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        self.acceptedAt = self.acceptedAt.filter { timestamp - $0.value < LoginPartConfirmations.lifetime }
        self.acceptedAt[url.absoluteString] = timestamp
        self.lock.unlock()
    }

    func consume(_ url: URL) -> Bool {
        let timestamp = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        guard let acceptedAt = self.acceptedAt.removeValue(forKey: url.absoluteString) else {
            return false
        }
        return timestamp - acceptedAt < LoginPartConfirmations.lifetime
    }
}

private let loginPartConfirmations = LoginPartConfirmations()

/// Records that the user accepted opening `url`, a result of `externalUrlWithLoginPart`, from a prompt
/// that showed where it really goes.
public func noteLoginPartConfirmed(_ url: URL) {
    loginPartConfirmations.note(url)
}

/// Whether the user has just accepted opening `url` (see `noteLoginPartConfirmed`). Answers true once.
public func consumeLoginPartConfirmation(_ url: URL) -> Bool {
    return loginPartConfirmations.consume(url)
}

private func comparableLinkHost(_ host: String) -> String {
    var host = (host.removingPercentEncoding ?? host).lowercased()
    while host.hasSuffix(".") {
        host.removeLast()
    }
    if host.hasPrefix("www.") {
        host.removeFirst(4)
    }
    return host
}

/// The host a link's visible text names, or nil when the text does not read as a web address.
/// Only text that is a single address counts ("vkudaxte.ru", "https://vkudaxte.ru/path"); a phrase,
/// an e-mail address or a bare word never names a host.
private func linkTextHost(_ text: String) -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty || text.contains(where: { $0.isWhitespace }) || text.contains("@") || !text.contains(".") {
        return nil
    }
    let lowercased = text.lowercased()
    let candidate: String
    if lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://") {
        candidate = text
    } else if text.contains("://") {
        return nil
    } else {
        candidate = "https://" + text
    }
    var parsed = URL(string: candidate)
    if parsed == nil, let encoded = candidate.addingPercentEncoding(withAllowedCharacters: urlCharacters) {
        parsed = URL(string: encoded)
    }
    guard let host = parsed?.host, !host.isEmpty else {
        return nil
    }
    let labels = comparableLinkHost(host).split(separator: ".")
    guard labels.count >= 2, let tld = labels.last, tld.count >= 2, !tld.allSatisfy({ $0.isNumber }) else {
        return nil
    }
    return host
}

/// The whole text when it is a single address in a scheme other than http(s): "tg://resolve?domain=x",
/// "ton://transfer/…". Such text names its destination exactly, host or not, so only the same address
/// matches it. Nil for anything else.
private func linkTextSchemeAddress(_ text: String) -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty || text.contains(where: { $0.isWhitespace }) {
        return nil
    }
    guard let separator = text.range(of: "://"), separator.upperBound < text.endIndex else {
        return nil
    }
    let scheme = text[text.startIndex ..< separator.lowerBound]
    guard let first = scheme.unicodeScalars.first, CharacterSet.letters.contains(first), scheme.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "+-.".unicodeScalars.contains($0) }) else {
        return nil
    }
    let lowercasedScheme = scheme.lowercased()
    if lowercasedScheme == "http" || lowercasedScheme == "https" {
        return nil
    }
    return text
}

/// An address as compared with a scheme-address link text: percent-decoded, case-folded, without a
/// trailing slash.
private func comparableSchemeAddress(_ address: String) -> String {
    var address = (address.removingPercentEncoding ?? address).lowercased()
    while address.hasSuffix("/") {
        address.removeLast()
    }
    return address
}

/// Where a formatted link really goes, when its visible text is itself an address on another host:
/// text "https://vkudaxte.ru" formatted as a link to google.com reads as one site and opens another.
/// Text that is an address in another scheme ("tg://send_stars?to=…") is held to the whole address:
/// it has no host to compare, and it reads as an in-app action while the link may open any site.
/// Returns the address the link opens (as the opener parses it), nil when the text names no host or
/// names the one the link opens. Any destination counts, t.me included: the point is the mismatch.
public func misleadingLinkDestination(text: String, url: String) -> String? {
    let trimmedUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if let textAddress = linkTextSchemeAddress(text) {
        if comparableSchemeAddress(textAddress) == comparableSchemeAddress(trimmedUrl) {
            return nil
        }
        if let destination = canonicalExternalUrl(from: trimmedUrl) {
            return urlRemovingLoginPart(destination).absoluteString
        }
        return trimmedUrl
    }
    guard let textHost = linkTextHost(text) else {
        return nil
    }
    let lowercasedUrl = trimmedUrl.lowercased()
    if lowercasedUrl.hasPrefix("mailto:") || lowercasedUrl.hasPrefix("tel:") {
        return trimmedUrl
    }
    let destination = canonicalExternalUrl(from: trimmedUrl)
    let destinationHost = destination.map { urlRemovingLoginPart($0) }?.host
    if let destinationHost, comparableLinkHost(destinationHost) == comparableLinkHost(textHost), externalUrlWithLoginPart(trimmedUrl) == nil {
        return nil
    }
    if let destination {
        return urlRemovingLoginPart(destination).absoluteString
    }
    return trimmedUrl
}

/// Misleading links seen in message text, by the address they open, with the text that disguised them.
/// The open prompt receives only the address, so text formatting records each misleading link it marks
/// (`noteMisleadingLink`) and the prompt looks the address up (`misleadingLinkText`). Bounded: the
/// oldest entries go first, and a link scrolled back into view is recorded again.
private final class MisleadingLinks: @unchecked Sendable {
    private static let limit = 256

    private let lock = NSLock()
    private var textByUrl: [String: String] = [:]
    private var order: [String] = []

    func note(url: String, text: String) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.textByUrl.updateValue(text, forKey: url) == nil {
            self.order.append(url)
            if self.order.count > MisleadingLinks.limit {
                self.textByUrl.removeValue(forKey: self.order.removeFirst())
            }
        }
    }

    func text(url: String) -> String? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.textByUrl[url]
    }
}

private let misleadingLinks = MisleadingLinks()

/// Records that `url` was shown behind `text`, an address on another host (see `misleadingLinkDestination`).
public func noteMisleadingLink(url: String, text: String) {
    misleadingLinks.note(url: url, text: text)
}

/// The text a misleading link to `url` was shown with, if one has been recorded.
public func misleadingLinkText(for url: String) -> String? {
    return misleadingLinks.text(url: url)
}

public func parseUrl(url: String, wasConcealed: Bool) -> (string: String, concealed: Bool) {
    var parsedUrlValue: URL?
    if url.hasPrefix("tel:") {
        return (url, false)
    } else if url.lowercased().hasPrefix("http://") || url.lowercased().hasPrefix("https://"), let parsed = URL(string: url) {
        parsedUrlValue = parsed
    } else if let parsed = URL(string: "https://" + url) {
        parsedUrlValue = parsed
    } else if let encoded = url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), let parsed = URL(string: encoded) {
        parsedUrlValue = parsed
    }
    let host = parsedUrlValue?.host ?? url
    
    let rawHost = (host as NSString).removingPercentEncoding ?? host
    var latin = CharacterSet()
    latin.insert(charactersIn: "A"..."Z")
    latin.insert(charactersIn: "a"..."z")
    latin.insert(charactersIn: "0"..."9")
    var punctuation = CharacterSet()
    punctuation.insert(charactersIn: ".-/+_?=")
    var hasLatin = false
    var hasNonLatin = false
    for c in rawHost {
        if c.unicodeScalars.allSatisfy(punctuation.contains) {
        } else if c.unicodeScalars.allSatisfy(latin.contains) {
            hasLatin = true
        } else {
            hasNonLatin = true
        }
    }
    var concealed = wasConcealed
    if hasLatin && hasNonLatin {
        concealed = true
    }
    
    var rawDisplayUrl: String
    if hasNonLatin {
        rawDisplayUrl = url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url
    } else {
        rawDisplayUrl = url
    }
    
    if let parsedUrlValue = parsedUrlValue, isConcealedUrlWhitelisted(parsedUrlValue) {
        concealed = false
    }
    
    let whitelistedSchemes: [String] = [
        "tel",
    ]
    if let parsedUrlValue = parsedUrlValue, let scheme = parsedUrlValue.scheme, whitelistedSchemes.contains(scheme) {
        concealed = false
    }
    
    if url.hasPrefix("tg://premium_multigift") || url.hasPrefix("tg://premium_offer") {
        concealed = false
    }
    
    return (rawDisplayUrl, concealed)
}
