import Foundation
import SwiftSignalKit
import TelegramCore
import PatchgramDesignCore
import TextFormat

// Patchgram "Whois": a geo/ASN lookup for an IP address or a domain, served by the free ip-api.com
// endpoint straight from the client (no Patchgram backend involved, no account data attached).
//
// The free tier is HTTP-only — TLS is a paid feature there — which is why the request is plain
// `http://`. The app's Info.plist already sets `NSAllowsArbitraryLoads`, so no extra ATS exception is
// needed. Nothing but the queried host is sent, and the response is only ever rendered locally or,
// on an explicit tap, pasted into a message the user sends themselves.
//
// ip-api.com rate-limits anonymous clients to 45 requests/minute per source address, so results are
// memoised for the lifetime of the process (bounded, with a TTL) — long-pressing the same address
// repeatedly costs one request.

public struct PatchgramWhoisInfo: Equatable {
    public let query: String
    public let ip: String?
    public let country: String?
    public let countryCode: String?
    public let regionName: String?
    public let city: String?
    public let zip: String?
    public let timezone: String?
    public let utcOffset: Int?
    public let isp: String?
    public let org: String?
    public let asDescription: String?
    public let asName: String?
    public let reverse: String?
    public let mobile: Bool
    public let proxy: Bool
    public let hosting: Bool

    // True when the lookup was made for a hostname rather than a literal address, in which case the
    // resolved address is worth showing alongside the location.
    public var queriedHostname: Bool {
        return !isPublicIPv4Address(self.query)
    }

    public var flag: String? {
        guard let countryCode = self.countryCode, countryCode.count == 2 else {
            return nil
        }
        var result = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else {
                return nil
            }
            guard let indicator = UnicodeScalar(scalar.value + 0x1F1E6 - 65) else {
                return nil
            }
            result.unicodeScalars.append(indicator)
        }
        return result
    }

    // "AS13335" pulled out of the API's `as` field ("AS13335 Cloudflare, Inc.").
    public var asNumber: String? {
        guard let asDescription = self.asDescription, !asDescription.isEmpty else {
            return nil
        }
        let number = asDescription.prefix(while: { $0 != " " })
        return number.isEmpty ? nil : String(number)
    }

    // The hosting provider, in decreasing order of usefulness.
    public var provider: String? {
        for candidate in [self.isp, self.org, self.asName] {
            if let candidate = candidate, !candidate.isEmpty {
                return candidate
            }
        }
        return nil
    }

    // First compact line under the long-pressed address: "🇦🇺 Sydney, Australia · 1.1.1.1".
    public var compactTitle: String? {
        var location: [String] = []
        if let city = self.city, !city.isEmpty {
            location.append(city)
        }
        if let country = self.country, !country.isEmpty {
            location.append(country)
        }
        var result = location.joined(separator: ", ")
        if let flag = self.flag {
            result = result.isEmpty ? flag : "\(flag) \(result)"
        }
        // For a hostname the resolved address is the piece the user cannot see in the message.
        if self.queriedHostname, let ip = self.ip, !ip.isEmpty {
            result = result.isEmpty ? ip : "\(result) · \(ip)"
        }
        return result.isEmpty ? nil : result
    }

    // Second compact line: "Cloudflare, Inc. · AS13335".
    public var compactSubtitle: String? {
        var components: [String] = []
        if let provider = self.provider {
            components.append(provider)
        }
        if let asNumber = self.asNumber {
            components.append(asNumber)
        }
        return components.isEmpty ? nil : components.joined(separator: " · ")
    }
}

public enum PatchgramWhois {
    private static let lock = NSLock()
    private static var cache: [String: (info: PatchgramWhoisInfo, timestamp: Double)] = [:]
    private static let cacheTimeout: Double = 60.0 * 60.0
    private static let cacheLimit = 128

    // The subset of a query we are willing to put in the request path. Anything else is rejected
    // outright rather than escaped, so a crafted "link" can never reach a different endpoint.
    private static func normalizedQuery(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 4, trimmed.count <= 253 else {
            return nil
        }
        if isPublicIPv4Address(trimmed) {
            return trimmed
        }
        guard trimmed.range(of: "^([a-z0-9](?:[a-z0-9\\-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", options: .regularExpression) != nil else {
            return nil
        }
        return trimmed
    }

    // True when long-pressing this host is worth offering a lookup at all.
    public static func isLookupSupported(host: String) -> Bool {
        guard let query = self.normalizedQuery(host) else {
            return false
        }
        // Telegram's own links and TON names resolve to nothing interesting.
        if query == "t.me" || query == "telegram.me" || query == "telegram.dog" || query.hasSuffix(".ton") {
            return false
        }
        return true
    }

    private static func cachedInfo(_ query: String) -> PatchgramWhoisInfo? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.cache[query] else {
            return nil
        }
        if CFAbsoluteTimeGetCurrent() - entry.timestamp > self.cacheTimeout {
            self.cache.removeValue(forKey: query)
            return nil
        }
        return entry.info
    }

    private static func storeInfo(_ info: PatchgramWhoisInfo, for query: String) {
        self.lock.lock()
        if self.cache.count >= self.cacheLimit {
            // Cheap eviction: the cache is a convenience, not a store worth an LRU.
            self.cache.removeAll()
        }
        self.cache[query] = (info, CFAbsoluteTimeGetCurrent())
        self.lock.unlock()
    }

    // Never fails: an unreachable service, a rate limit, or an unresolvable host all yield nil and
    // the caller simply omits the row.
    public static func lookup(host: String) -> Signal<PatchgramWhoisInfo?, NoError> {
        guard let query = self.normalizedQuery(host), self.isLookupSupported(host: host) else {
            return .single(nil)
        }
        if let cached = self.cachedInfo(query) {
            return .single(cached)
        }

        let fields = "status,message,country,countryCode,regionName,city,zip,timezone,offset,isp,org,as,asname,reverse,mobile,proxy,hosting,query"
        guard let escaped = query.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))),
              let url = URL(string: "http://ip-api.com/json/\(escaped)?fields=\(fields)") else {
            return .single(nil)
        }

        return Signal { subscriber in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12.0)
            request.httpMethod = "GET"

            let task = URLSession.shared.dataTask(with: request, completionHandler: { data, _, _ in
                let info = data.flatMap { self.parse(data: $0, query: query) }
                if let info = info {
                    self.storeInfo(info, for: query)
                }
                subscriber.putNext(info)
                subscriber.putCompletion()
            })
            task.resume()

            return ActionDisposable {
                task.cancel()
            }
        }
    }

    private static func parse(data: Data, query: String) -> PatchgramWhoisInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return nil
        }
        // "fail" covers a private range, an unresolvable host, and the rate limit alike.
        guard (object["status"] as? String) == "success" else {
            return nil
        }

        func string(_ key: String) -> String? {
            guard let value = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return nil
            }
            return value
        }

        return PatchgramWhoisInfo(
            query: query,
            ip: string("query"),
            country: string("country"),
            countryCode: string("countryCode"),
            regionName: string("regionName"),
            city: string("city"),
            zip: string("zip"),
            timezone: string("timezone"),
            utcOffset: (object["offset"] as? NSNumber)?.intValue,
            isp: string("isp"),
            org: string("org"),
            asDescription: string("as"),
            asName: string("asname"),
            reverse: string("reverse"),
            mobile: (object["mobile"] as? Bool) ?? false,
            proxy: (object["proxy"] as? Bool) ?? false,
            hosting: (object["hosting"] as? Bool) ?? false
        )
    }
}

// Builds the long form of a lookup as message text plus the bold ranges for its labels. Entity
// offsets are UTF-16, which is what Telegram expects — hence the NSString-based length tracking (the
// flag emoji in the header is a surrogate pair, so counting Characters would be wrong).
public func patchgramWhoisReport(_ info: PatchgramWhoisInfo) -> (text: String, entities: [MessageTextEntity]) {
    var text = ""
    var entities: [MessageTextEntity] = []

    func currentLength() -> Int {
        return (text as NSString).length
    }

    // The host and the address are the two values worth lifting back out of the message, so they go
    // in as code: Telegram copies a code range on tap.
    func appendMonospaced(_ value: String) {
        let start = currentLength()
        text += value
        entities.append(MessageTextEntity(range: start ..< currentLength(), type: .Code))
    }

    if let flag = info.flag {
        text += "\(flag) "
    }
    appendMonospaced(info.query)
    if info.queriedHostname, let ip = info.ip, !ip.isEmpty {
        text += "\n"
        appendMonospaced(ip)
    }
    text += "\n"

    func appendRow(_ label: String, _ value: String?, monospacedValue: Bool = false) {
        guard let value = value, !value.isEmpty else {
            return
        }
        text += "\n"
        let labelStart = currentLength()
        text += "\(patchgramLocalized(label)): "
        entities.append(MessageTextEntity(range: labelStart ..< currentLength(), type: .Bold))
        if monospacedValue {
            appendMonospaced(value)
        } else {
            text += value
        }
    }

    // City, region and country read better as one line than as three labelled rows.
    var locality = info.city
    if let zip = info.zip, let value = locality {
        locality = "\(value) \(zip)"
    }
    let location = [locality, info.regionName, info.country].compactMap { $0 }.filter { !$0.isEmpty }
    appendRow("Location", location.isEmpty ? nil : location.joined(separator: ", "))
    if let timezone = info.timezone {
        var value = timezone
        if let offset = info.utcOffset {
            let sign = offset < 0 ? "-" : "+"
            let absolute = abs(offset)
            value += String(format: " (UTC%@%02d:%02d)", sign, absolute / 3600, (absolute % 3600) / 60)
        }
        appendRow("Time zone", value)
    }
    appendRow("Provider", info.isp)
    // The organization is only worth a row when it says something the provider did not.
    if let org = info.org, org != info.isp {
        appendRow("Organization", org)
    }
    appendRow("AS", info.asDescription)
    appendRow("Reverse DNS", info.reverse, monospacedValue: true)

    var markers: [String] = []
    if info.hosting {
        markers.append(patchgramLocalized("Datacenter"))
    }
    if info.proxy {
        markers.append(patchgramLocalized("Proxy or VPN"))
    }
    if info.mobile {
        markers.append(patchgramLocalized("Mobile network"))
    }
    if !markers.isEmpty {
        appendRow("Type", markers.joined(separator: ", "))
    }

    return (text, entities)
}
