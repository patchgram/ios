import Foundation

private var failures = 0
private var checks = 0
private func check(_ actual: String?, _ expected: String?, _ name: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(name): expected \(String(describing: expected)), got \(String(describing: actual))")
    }
}

private func checkTrue(_ value: Bool, _ name: String) {
    checks += 1
    if !value { failures += 1; print("FAIL \(name)") }
}

private func query(_ expression: String, emoji: String = "👨‍💼", id: Int64 = 5283202115047545146) -> String? {
    let occurrences = [PatchgramCalcmulaEmojiOccurrence(range: (expression as NSString).range(of: emoji), fileId: id)]
    let arguments = patchgramCalcmulaGiftArguments(expression: expression, emojis: occurrences)
    return patchgramCalcmulaGiftQuery(expression: expression, arguments: arguments, giftIdsByEmojiId: mapping)
}

private func parsed(_ input: String) -> String? {
    return patchgramCalcmulaExpressionRange(in: input).map { (input as NSString).substring(with: $0) }
}

let emojiId: Int64 = 5283202115047545146
let mapping = [String(emojiId): "5837059369300132790"]
let expression = "gift(👨‍💼) in rub"
let range = (expression as NSString).range(of: "👨‍💼")
let argument = PatchgramCalcmulaGiftArgument(range: range, fileId: emojiId, quoted: false)
check(patchgramCalcmulaGiftQuery(expression: expression, arguments: [argument], giftIdsByEmojiId: mapping), "gift(\"5837059369300132790\") in rub", "premium emoji becomes a quoted gift ID")
check(patchgramCalcmulaGiftQuery(expression: expression, arguments: [argument], giftIdsByEmojiId: [:]), nil, "an unmapped gift is not sent to the calculator")
check(query("gift(👨‍💼) in rub"), "gift(\"5837059369300132790\") in rub", "detect an unquoted first argument")
check(query("gift(\"👨‍💼\") * 2"), "gift(\"5837059369300132790\") * 2", "existing double quotes are not duplicated")
check(query("gift('👨‍💼', \"model\")"), "gift('5837059369300132790', \"model\")", "other gift arguments are preserved")
check(query("GIFT ( 👨‍💼 ) / 3 in rub"), "GIFT ( \"5837059369300132790\" ) / 3 in rub", "whitespace and arithmetic are preserved")
check(query("mygift(👨‍💼)"), "mygift(👨‍💼)", "do not rewrite a different function")
check(query("\"gift(👨‍💼)\""), "\"gift(👨‍💼)\"", "do not rewrite function-like text inside a string")
check(query("gift(\"name👨‍💼\")"), "gift(\"name👨‍💼\")", "do not replace an emoji within a longer argument")
check(query("🌍\ngift(👨‍💼) in rub"), "🌍\ngift(\"5837059369300132790\") in rub", "UTF-16 ranges survive preceding emoji and a newline")
check(parsed("  gift(👨‍💼) in rub= \n"), "gift(👨‍💼) in rub", "trim one equals sign without losing expression offsets")
check(parsed("gift(👨‍💼)=="), nil, "double equals is not the trigger")
check(parsed(" = "), nil, "an empty expression does not trigger")
check(parsed("gift(👨‍💼)"), nil, "no equals sign does not trigger")
check(parsed(String(repeating: "a", count: 4097) + "="), nil, "bound request size")

let multiple = "gift(👨‍💼) + 2 * gift(🐻) in rub"
let secondId: Int64 = 42
let occurrences = [
    PatchgramCalcmulaEmojiOccurrence(range: (multiple as NSString).range(of: "👨‍💼"), fileId: emojiId),
    PatchgramCalcmulaEmojiOccurrence(range: (multiple as NSString).range(of: "🐻"), fileId: secondId)
]
check(patchgramCalcmulaGiftQuery(expression: multiple, arguments: patchgramCalcmulaGiftArguments(expression: multiple, emojis: occurrences), giftIdsByEmojiId: mapping.merging(["42": "99"], uniquingKeysWith: { $1 })), "gift(\"5837059369300132790\") + 2 * gift(\"99\") in rub", "replace multiple gift arguments without shifting UTF-16 offsets")
let json = Data("{\"5837059369300132790\":\"5283202115047545146\"}".utf8)
check(patchgramCalcmulaEmojiMapping(data: json)?[String(emojiId)], "5837059369300132790", "invert gift-to-emoji mapping without losing 64-bit precision")
checkTrue(patchgramCalcmulaEmojiMapping(data: Data("{\"1\":42}".utf8)) == nil, "reject numeric JSON IDs rather than rounding them")
checkTrue(patchgramCalcmulaEmojiMapping(data: Data("{\"1\":\"42\",\"2\":\"42\"}".utf8))?.isEmpty == true, "valid ambiguity produces an empty mapping instead of a failed refresh")
checkTrue(patchgramCalcmulaEmojiMapping(data: Data("{}".utf8))?.isEmpty == true, "a valid empty dictionary is not a network failure")
let namesJSON = Data("{\"Scared Cat\":\"5837059369300132790\"}".utf8)
check(patchgramCalcmulaGiftNames(data: namesJSON)?["5837059369300132790"], "Scared Cat", "invert name-to-ID dictionary without losing gift ID precision")

private func displayed(_ text: String, occurrences: [PatchgramCalcmulaEmojiOccurrence], names: [String: String] = ["5837059369300132790": "Scared Cat", "99": "Bear"]) -> String {
    let original = text as NSString
    let result = NSMutableString(string: text)
    let arguments = patchgramCalcmulaGiftArguments(expression: text, emojis: occurrences)
    let ids = mapping.merging(["42": "99"], uniquingKeysWith: { $1 })
    for edit in patchgramCalcmulaGiftDisplayEdits(expression: text, arguments: arguments, giftIdsByEmojiId: ids, namesByGiftId: names).sorted(by: { $0.range.location > $1.range.location }) {
        result.replaceCharacters(in: edit.range, with: original.substring(with: edit.emojiRange) + edit.suffix)
    }
    return result as String
}
let firstOccurrence = PatchgramCalcmulaEmojiOccurrence(range: range, fileId: emojiId)
check(displayed(expression, occurrences: [firstOccurrence]), "👨‍💼 Scared Cat in rub", "display emoji and gift name instead of gift()")
check(displayed(multiple, occurrences: occurrences), "👨‍💼 Scared Cat + 2 * 🐻 Bear in rub", "display multiple gifts with arithmetic intact")
let modelExpression = "gift(\"👨‍💼\", model: \"black\") in rub"
check(displayed(modelExpression, occurrences: [PatchgramCalcmulaEmojiOccurrence(range: (modelExpression as NSString).range(of: "👨‍💼"), fileId: emojiId)]), "👨‍💼 Scared Cat (model: \"black\") in rub", "keep model arguments visible after replacing function wrapper")
check(displayed(expression, occurrences: [firstOccurrence], names: [:]), "👨‍💼 Gift 5837059369300132790 in rub", "missing name uses the actual gift ID rather than an invented title")

private final class DictionaryProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var status = 200
    private static var body = Data()
    private static var error: URLError?
    private static var requests: [URLRequest] = []
    static func prepare(status: Int = 200, body: Data = Data(), error: URLError? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.status = status; self.body = body; self.error = error; self.requests = []
    }
    static func recordedRequests() -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }
    override class func canInit(with request: URLRequest) -> Bool { return true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { return request }
    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(self.request)
        let status = Self.status, body = Self.body, error = Self.error
        Self.lock.unlock()
        if let error {
            self.client?.urlProtocol(self, didFailWithError: error)
        } else {
            let response = HTTPURLResponse(url: self.request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Last-Modified": "Thu, 01 Oct 2026 10:00:00 GMT"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: body)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

private func dictionary(_ cacheURL: URL) -> PatchgramCalcmulaEmojiDictionary {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DictionaryProtocol.self]
    return PatchgramCalcmulaEmojiDictionary(cacheURL: cacheURL, session: URLSession(configuration: config))
}
private func waitUntil(_ ready: () -> Bool) {
    let deadline = Date().addingTimeInterval(5.0)
    while !ready() && Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    checkTrue(ready(), "asynchronous dictionary callback completes")
}
private func lookup(_ cache: PatchgramCalcmulaEmojiDictionary, _ ids: [Int64]) -> [String: String] {
    var result: [String: String]?
    cache.mapping(for: ids) { result = $0 }
    waitUntil { result != nil }
    return result ?? [:]
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let cacheURL = directory.appendingPathComponent("emoji.json")
DictionaryProtocol.prepare(body: json)
let cold = dictionary(cacheURL)
cold.refreshOnLaunch(); cold.refreshOnLaunch()
check(lookup(cold, [emojiId])[String(emojiId)], "5837059369300132790", "cold lookup waits for the first dictionary download")
_ = lookup(cold, [emojiId]); _ = lookup(cold, [42]); cold.refreshOnLaunch()
checkTrue(DictionaryProtocol.recordedRequests().count == 1, "one download shared by preload, accounts and lookups")
checkTrue(FileManager.default.fileExists(atPath: cacheURL.path), "save a dictionary for the next launch")

DictionaryProtocol.prepare(status: 304)
let relaunched = dictionary(cacheURL)
check(lookup(relaunched, [emojiId])[String(emojiId)], "5837059369300132790", "saved mapping is usable immediately after relaunch")
_ = lookup(relaunched, [42])
checkTrue(DictionaryProtocol.recordedRequests().count == 1, "refresh once again on a new launch")
check(DictionaryProtocol.recordedRequests().first?.value(forHTTPHeaderField: "If-Modified-Since"), "Thu, 01 Oct 2026 10:00:00 GMT", "conditional refresh sends the saved Last-Modified header")
check(lookup(relaunched, [emojiId])[String(emojiId)], "5837059369300132790", "304 preserves the saved mapping")

DictionaryProtocol.prepare(error: URLError(.notConnectedToInternet))
let offline = dictionary(cacheURL)
_ = lookup(offline, [42])
check(lookup(offline, [emojiId])[String(emojiId)], "5837059369300132790", "offline launch keeps the saved mapping")
checkTrue(DictionaryProtocol.recordedRequests().count == 1, "failed refresh does not repeat for each expression")

DictionaryProtocol.prepare(body: Data("not json".utf8))
let invalid = dictionary(cacheURL)
_ = lookup(invalid, [42])
check(lookup(invalid, [emojiId])[String(emojiId)], "5837059369300132790", "malformed response does not overwrite the saved mapping")

DictionaryProtocol.prepare(body: Data("{\"1\":\"5283202115047545146\",\"2\":\"5283202115047545146\"}".utf8))
let ambiguous = dictionary(cacheURL)
_ = lookup(ambiguous, [42])
check(lookup(ambiguous, [emojiId])[String(emojiId)], nil, "a successful ambiguous refresh removes obsolete cached IDs")
DictionaryProtocol.prepare(body: json)
_ = lookup(dictionary(cacheURL), [42])
DictionaryProtocol.prepare(body: Data("{}".utf8))
let emptied = dictionary(cacheURL)
_ = lookup(emptied, [42])
check(lookup(emptied, [emojiId])[String(emojiId)], nil, "a successful empty refresh removes obsolete cached IDs")

DictionaryProtocol.prepare(body: namesJSON)
let namesConfig = URLSessionConfiguration.ephemeral
namesConfig.protocolClasses = [DictionaryProtocol.self]
let namesCache = PatchgramCalcmulaEmojiDictionary(cacheURL: directory.appendingPathComponent("names.json"), session: URLSession(configuration: namesConfig), url: URL(string: "https://api.changes.tg/names")!, decoder: patchgramCalcmulaGiftNames)
namesCache.refreshOnLaunch(); namesCache.refreshOnLaunch()
check(lookup(namesCache, [5837059369300132790])["5837059369300132790"], "Scared Cat", "names dataset downloads and decodes through the shared cache implementation")
_ = lookup(namesCache, [5837059369300132790])
checkTrue(DictionaryProtocol.recordedRequests().count == 1, "names do not download again for each calculation")
check(DictionaryProtocol.recordedRequests().first?.url?.absoluteString, "https://api.changes.tg/names", "names requests use their own endpoint")

let legacyURL = directory.appendingPathComponent("legacy.json")
try! Data("{\"giftIdsByEmojiId\":{\"5283202115047545146\":\"5837059369300132790\"},\"lastModified\":\"Thu, 01 Oct 2026 10:00:00 GMT\"}".utf8).write(to: legacyURL)
DictionaryProtocol.prepare(status: 304)
let legacy = dictionary(legacyURL)
_ = lookup(legacy, [42])
check(lookup(legacy, [emojiId])[String(emojiId)], "5837059369300132790", "old installed emoji cache remains usable after schema update")
try? FileManager.default.removeItem(at: directory)

if failures != 0 { exit(1) }
print("Calcmula gift checks passed: \(checks)")
