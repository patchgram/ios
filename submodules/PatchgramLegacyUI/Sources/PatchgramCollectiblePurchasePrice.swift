import Foundation

/// Historical TON/USD observations. USDT is deliberately not treated as dollars.
public enum PatchgramCollectiblePurchasePrice {
    // The archive is sparse: explicitly accept the last observation within 24 hours,
    // matching the setting's description. Never widen the window after a failure.
    static let maximumAge: TimeInterval = 86400
    private static let cache: NSCache<NSNumber, NSDecimalNumber> = {
        let cache = NSCache<NSNumber, NSDecimalNumber>()
        cache.countLimit = 128
        return cache
    }()

    public static func cents(nano: Int64, price: Decimal) -> Int64? {
        guard nano >= 0, !price.isNaN, price > 0 else {
            return nil
        }
        var nanoValue = Decimal(nano)
        var rate = price
        var product = Decimal()
        guard NSDecimalMultiply(&product, &nanoValue, &rate, .plain) == .noError else {
            return nil
        }
        var divisor = Decimal(10000000)
        var value = Decimal()
        guard NSDecimalDivide(&value, &product, &divisor, .plain) == .noError else {
            return nil
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        guard rounded >= 0, rounded <= Decimal(Int64.max) else {
            return nil
        }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    static func parse(_ data: Data, timestamp: Int32) -> Decimal? {
        guard data.count <= 65536,
            let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = envelope["data"] as? [String: Any],
            result["asset_id"] as? String == "toncoin",
            result["quote_currency"] as? String == "USD",
            let kind = result["kind"] as? String,
            kind == "telegram_snapshot" || kind == "api_snapshot",
            let priceText = result["price"] as? String,
            priceText.range(of: "\\A(0|[1-9][0-9]{0,11})(\\.[0-9]{1,18})?\\z", options: .regularExpression) != nil,
            let price = Decimal(string: priceText, locale: Locale(identifier: "en_US_POSIX")), price > 0,
            let requestedText = result["requested_at"] as? String,
            let observedText = result["observed_at"] as? String,
            let age = result["age_seconds"] as? Double,
            age.isFinite, age >= 0, age <= maximumAge,
            let source = result["source"] as? [String: Any],
            let provider = source["provider"] as? String, !provider.isEmpty else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        func date(_ text: String) -> Date? {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let value = formatter.date(from: text) {
                return value
            }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: text)
        }
        guard let requested = date(requestedText), let observed = date(observedText),
            abs(requested.timeIntervalSince1970 - TimeInterval(timestamp)) < 0.001 else {
            return nil
        }
        let actualAge = requested.timeIntervalSince(observed)
        guard actualAge >= 0, actualAge <= maximumAge, abs(actualAge - age) < 0.01 else {
            return nil
        }
        return price
    }

    /// Completion is always asynchronous on the main queue; cancellation suppresses it.
    public static func request(timestamp: Int32, completion: @escaping (Decimal?) -> Void) -> Request? {
        guard timestamp > 0, TimeInterval(timestamp) <= Date().timeIntervalSince1970 else {
            return nil
        }
        let request = Request(timestamp: timestamp, completion: completion)
        if let cached = cache.object(forKey: NSNumber(value: timestamp)) {
            DispatchQueue.main.async {
                request.finish(cached.decimalValue)
            }
        } else {
            request.start()
        }
        return request
    }

    public final class Request: NSObject, URLSessionDataDelegate {
        private let timestamp: Int32
        private var completion: ((Decimal?) -> Void)?
        private var session: URLSession?
        private var body = Data()

        fileprivate init(timestamp: Int32, completion: @escaping (Decimal?) -> Void) {
            self.timestamp = timestamp
            self.completion = completion
        }

        fileprivate func start() {
            let formatter = ISO8601DateFormatter()
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.formatOptions = [.withInternetDateTime]
            var components = URLComponents(string: "https://gram.rin.ms/v1/ton/price")!
            components.queryItems = [
                URLQueryItem(name: "at", value: formatter.string(from: Date(timeIntervalSince1970: TimeInterval(self.timestamp)))),
                URLQueryItem(name: "max_age_seconds", value: "86400")
            ]
            var request = URLRequest(url: components.url!)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("GramPricesClient/1.0", forHTTPHeaderField: "User-Agent")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 5
            configuration.timeoutIntervalForResource = 5
            configuration.urlCache = nil
            configuration.httpShouldSetCookies = false
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
            self.session = session
            session.dataTask(with: request).resume()
        }

        public func cancel() {
            self.completion = nil
            self.session?.invalidateAndCancel()
            self.session = nil
        }

        fileprivate func finish(_ price: Decimal?) {
            let completion = self.completion
            self.completion = nil
            self.session?.invalidateAndCancel()
            self.session = nil
            if completion != nil, let price {
                PatchgramCollectiblePurchasePrice.cache.setObject(NSDecimalNumber(decimal: price), forKey: NSNumber(value: self.timestamp))
            }
            completion?(price)
        }

        public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let response = response as? HTTPURLResponse,
                response.statusCode == 200, response.mimeType?.lowercased() == "application/json",
                response.expectedContentLength <= 65536 else {
                completionHandler(.cancel)
                self.finish(nil)
                return
            }
            completionHandler(.allow)
        }

        public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard self.body.count + data.count <= 65536 else {
                self.finish(nil)
                return
            }
            self.body.append(data)
        }

        public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            self.finish(error == nil ? PatchgramCollectiblePurchasePrice.parse(self.body, timestamp: self.timestamp) : nil)
        }

        public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
