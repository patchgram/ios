import Foundation
import SwiftSignalKit

private let patchgramGTranslateSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15.0
    return URLSession(configuration: configuration)
}()

// The endpoint takes the text in the query string, so a chunk has to stay well inside what a URL
// can carry once escaped. 1500 characters is what Swiftgram's backend uses.
private let patchgramGTranslateChunkLimit = 1500

private func patchgramGTranslateLanguage(_ language: String) -> String {
    var language = language.lowercased()
    if language.hasSuffix("-raw") {
        language = String(language.dropLast(4))
    }
    switch language {
    case "zh", "zh-hans":
        return "zh-CN"
    case "zh-hant":
        return "zh-TW"
    case "he":
        return "iw"
    default:
        return language.components(separatedBy: ["-", "_"]).first ?? language
    }
}

/// Splits text into request-sized chunks on sentence boundaries, keeping every character — the
/// chunks concatenate back into the original, so line breaks and spacing survive translation.
///
/// The previous split was one request per line: a message of thirty lines fired thirty requests at
/// once, and a single long line with no break went out as one oversized URL the endpoint refused.
private func patchgramGTranslateChunks(_ text: String) -> [String] {
    var chunks: [String] = []
    var current = ""
    text.enumerateSubstrings(in: text.startIndex ..< text.endIndex, options: [.bySentences, .substringNotRequired]) { _, _, enclosingRange, _ in
        let sentence = String(text[enclosingRange])
        if current.isEmpty {
            current = sentence
        } else if current.count + sentence.count <= patchgramGTranslateChunkLimit {
            current += sentence
        } else {
            chunks.append(current)
            current = sentence
        }
    }
    if !current.isEmpty {
        chunks.append(current)
    }
    if chunks.isEmpty && !text.isEmpty {
        chunks = [text]
    }
    // A single sentence can still be longer than the limit on its own; split it on length rather
    // than send a request that is certain to fail.
    return chunks.flatMap { chunk -> [String] in
        guard chunk.count > patchgramGTranslateChunkLimit else {
            return [chunk]
        }
        var parts: [String] = []
        var remainder = Substring(chunk)
        while !remainder.isEmpty {
            let end = remainder.index(remainder.startIndex, offsetBy: patchgramGTranslateChunkLimit, limitedBy: remainder.endIndex) ?? remainder.endIndex
            parts.append(String(remainder[remainder.startIndex ..< end]))
            remainder = remainder[end...]
        }
        return parts
    }
}

private func patchgramGTranslateRequest(_ text: String, toLang: String) -> Signal<String?, NoError> {
    return Signal { subscriber in
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: patchgramGTranslateLanguage(toLang)),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components.url else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }

        let task = patchgramGTranslateSession.dataTask(with: url) { data, response, _ in
            // A failure reports nothing rather than echoing the source text back: a "translation"
            // identical to the original reads as a translation into the same language, and the
            // caller cannot tell the two apart.
            guard let data,
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let rows = object.first as? [Any] else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return
            }

            let result = rows.compactMap { row -> String? in
                guard let pair = row as? [Any], let value = pair.first as? String else {
                    return nil
                }
                return value
            }.joined()
            subscriber.putNext(result.isEmpty ? nil : result)
            subscriber.putCompletion()
        }
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

/// Translates text through the same public Google endpoint Swiftgram's GTranslate backend uses.
/// Returns nil when any chunk fails, so half a translation is never passed off as a whole one.
public func patchgramGTranslate(_ text: String, toLang: String) -> Signal<String?, NoError> {
    let chunks = patchgramGTranslateChunks(text)
    guard !chunks.isEmpty else {
        return .single(nil)
    }
    let signals = chunks.map { chunk -> Signal<String?, NoError> in
        guard !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .single(chunk)
        }
        return patchgramGTranslateRequest(chunk, toLang: toLang)
    }
    return combineLatest(signals)
    |> map { results -> String? in
        var parts: [String] = []
        for result in results {
            guard let result else {
                return nil
            }
            parts.append(result)
        }
        return parts.joined()
    }
}
