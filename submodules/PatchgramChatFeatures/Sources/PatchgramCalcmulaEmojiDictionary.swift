import Foundation

/// Public dictionaries: one conditional refresh per dataset/process, shared by every account/chat.
public final class PatchgramCalcmulaEmojiDictionary {
    public static let shared = make(path: "emoji", filename: "patchgram-calcmula-emoji.json", decoder: patchgramCalcmulaEmojiMapping)
    public static let names = make(path: "names", filename: "patchgram-calcmula-names.json", decoder: patchgramCalcmulaGiftNames)

    private static func make(path: String, filename: String, decoder: @escaping (Data) -> [String: String]?) -> PatchgramCalcmulaEmojiDictionary {
        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(filename)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10.0
        configuration.timeoutIntervalForResource = 15.0
        return PatchgramCalcmulaEmojiDictionary(cacheURL: cacheURL, session: URLSession(configuration: configuration), url: URL(string: "https://api.changes.tg/\(path)")!, decoder: decoder)
    }

    private struct Cache: Codable {
        let values: [String: String]
        let lastModified: String?
        private enum CodingKeys: String, CodingKey { case values, giftIdsByEmojiId, lastModified }
        init(values: [String: String], lastModified: String?) { self.values = values; self.lastModified = lastModified }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.values = try container.decodeIfPresent([String: String].self, forKey: .values) ?? container.decode([String: String].self, forKey: .giftIdsByEmojiId)
            self.lastModified = try container.decodeIfPresent(String.self, forKey: .lastModified)
        }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.values, forKey: .values)
            try container.encodeIfPresent(self.lastModified, forKey: .lastModified)
        }
    }

    private let queue = DispatchQueue(label: "Patchgram.CalcmulaEmoji", qos: .utility)
    private let cacheURL: URL?
    private let session: URLSession
    private let url: URL
    private let decodeMapping: (Data) -> [String: String]?
    private var cache = Cache(values: [:], lastModified: nil)
    private var cacheLoaded = false
    private var refreshStarted = false
    private var dataTask: URLSessionDataTask?
    private var completions: [([String: String]) -> Void] = []

    public init(cacheURL: URL?, session: URLSession, url: URL = URL(string: "https://api.changes.tg/emoji")!, decoder: @escaping (Data) -> [String: String]? = patchgramCalcmulaEmojiMapping) {
        self.cacheURL = cacheURL
        self.session = session
        self.url = url
        self.decodeMapping = decoder
    }

    public func refreshOnLaunch() {
        self.queue.async {
            self.loadCache()
            self.refresh()
        }
    }

    public func mapping(for emojiIds: [Int64], completion: @escaping ([String: String]) -> Void) {
        self.queue.async {
            self.loadCache()
            self.refresh()
            if emojiIds.allSatisfy({ self.cache.values[String($0)] != nil }) || self.dataTask == nil {
                let mapping = self.cache.values
                DispatchQueue.main.async { completion(mapping) }
            } else {
                self.completions.append(completion)
            }
        }
    }

    private func loadCache() {
        guard !self.cacheLoaded else { return }
        self.cacheLoaded = true
        if let cacheURL = self.cacheURL,
           let data = try? Data(contentsOf: cacheURL), data.count <= 1_048_576,
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            self.cache = cache
        }
    }

    private func refresh() {
        guard !self.refreshStarted else { return }
        self.refreshStarted = true
        var request = URLRequest(url: self.url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Patchgram/1.0", forHTTPHeaderField: "User-Agent")
        if let lastModified = self.cache.lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
        let task = self.session.dataTask(with: request) { data, response, error in
            self.queue.async {
                self.dataTask = nil
                if error == nil, let response = response as? HTTPURLResponse, response.statusCode == 200,
                   let data, let mapping = self.decodeMapping(data) {
                    self.cache = Cache(values: mapping, lastModified: response.value(forHTTPHeaderField: "Last-Modified"))
                    if let cacheURL = self.cacheURL, let data = try? JSONEncoder().encode(self.cache) {
                        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: cacheURL, options: .atomic)
                    }
                }
                // A 304, network failure or invalid JSON keeps the saved dictionary usable.
                let completions = self.completions
                self.completions.removeAll()
                let mapping = self.cache.values
                DispatchQueue.main.async {
                    for completion in completions { completion(mapping) }
                }
            }
        }
        self.dataTask = task
        task.resume()
    }
}
