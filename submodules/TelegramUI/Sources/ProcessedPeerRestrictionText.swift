import Foundation

func processedPeerRestrictionText(_ text: String, fallback: String = "") -> String {
    // Keep the server's entire explanation, including colons and URLs. The last line is the
    // reason/platform code added by Peer.restrictionText and shown separately by the bubble.
    if text.hasSuffix(")"), let range = text.range(of: "\n(", options: .backwards) {
        let explanation = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let code = String(text[text.index(after: range.lowerBound)...])
        return "\(explanation.isEmpty ? fallback : explanation)\n\(code)"
    }
    let explanation = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return explanation.isEmpty ? fallback : explanation
}
