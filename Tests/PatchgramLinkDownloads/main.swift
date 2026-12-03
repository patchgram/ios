import Foundation

var failures = 0
func check(_ value: @autoclosure () -> Bool, _ reason: String) {
    if !value() { failures += 1; print("FAIL: " + reason) }
}
func message(_ text: String, attributes: [MessageAttribute] = [], media: Media? = nil) -> EnqueueMessage {
    .message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: media.map { .standalone(media: $0) }, threadId: 7, replyToMessageId: 8, replyToStoryId: 9, localGroupingKey: nil, correlationId: 10, bubbleUpEmojiOrStickersets: [])
}
let url = "https://vm.tiktok.com/ZN8SDyjsK/"
for input in [url + " привет", url + "\nпривет", url + "\n\nстрока 1\nстрока 2", "  " + url + "\t👋 текст  "] {
    check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(input)]) != nil, "TikTok with user caption must be intercepted")
}
for input in ["текст " + url, "https://tiktok.com.evil.invalid/video/1 подпись", "http://vm.tiktok.com/a текст", "https://user:pass@vm.tiktok.com/a текст", "https://x.com/u/status/1 текст"] {
    check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(input)]) == nil, "ordinary or unsafe messages must remain ordinary")
}
check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(url), message(url)]) == nil, "multiple outgoing messages must not be intercepted")
check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(url, media: TelegramMediaImage())]) == nil, "captions on attached media must not be intercepted")
PatchgramRuntime.downloadTikTokFromLink = false
check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(url + " текст")]) == nil, "disabled TikTok downloader must not intercept")
PatchgramRuntime.downloadTikTokFromLink = true

let video = TelegramMediaFile(isVideo: true)
for (input, expected) in [(url + " привет", "привет\nsource"), (url + "\n👋 строка 1\nстрока 2", "👋 строка 1\nстрока 2\nsource"), (url, "source"), ("  " + url + "\n\t  ", "source")] {
    let messages = patchgramEnqueueDownloadedMedia([video, video], using: message(input))!
    if case let .message(text, attributes, _, _, thread, reply, story, _, correlation, _) = messages[0] {
        check(text == expected, "downloaded media must carry user text and source")
        check(thread == 7 && reply == 8 && story == 9 && correlation == 10, "caption conversion must retain sending context")
        if !expected.isEmpty {
            let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap { $0.entities }
            check(entities.contains(MessageTextEntity(range: (expected.utf16.count - 6)..<expected.utf16.count, type: .TextUrl(url: url))), "source must be a UTF-16 text-link to the original video")
            check(attributes.contains { ($0 as? OutgoingContentInfoMessageAttribute)?.flags.contains(.disableLinkPreviews) == true }, "video caption links must not generate a preview")
        }
    }
    if case let .message(text, _, _, _, _, _, _, _, _, _) = messages[1] { check(text.isEmpty, "album must not repeat the caption") }
}

for hidden in [false, true] {
    PatchgramRuntime.hidePreviewLinks = hidden
    let input = message(url + " привет", attributes: [OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews)])
    let result = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: url)!, template: input, service: .tiktok).values.first!
    if case let .success(messages) = result, case let .message(text, attributes, _, _, _, _, _, _, _, _) = messages[0] {
        check(text == "привет\nsource", "preview mode must use the same caption")
        check(attributes.compactMap { $0 as? WebpagePreviewMessageAttribute }.first?.leadingPreview == true, "TikTok preview must be above text")
        if case let .message(_, effectiveAttributes, _, media, _, _, _, _, _, _) = messages[0].withPatchgramLinkPreviewPolicy() {
            check(media?.media is TelegramMediaWebpage, "Hide Preview Links must preserve an explicit TikTok preview")
            check(!effectiveAttributes.contains { ($0 as? OutgoingContentInfoMessageAttribute)?.flags.contains(.disableLinkPreviews) == true }, "explicit TikTok preview must clear inherited preview suppression")
        }
    } else { check(false, "preview resolution must succeed") }
    if case let .message(_, _, _, media, _, _, _, _, _, _) = message("https://example.com", media: TelegramMediaWebpage()).withPatchgramLinkPreviewPolicy() {
        check((media == nil) == hidden, "ordinary links must still respect Hide Preview Links")
    }
}
// Caption remapping must preserve Unicode, formatting, and custom emoji ranges.
let formattedInput = url + "\n👋 café"
let offset = (url + "\n").utf16.count
let formatted = message(formattedInput, attributes: [TextEntitiesMessageAttribute(entities: [
    MessageTextEntity(range: 0 ..< url.utf16.count, type: .Url),
    MessageTextEntity(range: 0 ..< formattedInput.utf16.count, type: .Bold),
    MessageTextEntity(range: offset ..< (offset + 2), type: .CustomEmoji(stickerPack: nil, fileId: 42))
])])
if let result = patchgramEnqueueDownloadedMedia([video], using: formatted), case let .message(text, attributes, _, _, _, _, _, _, _, _) = result[0] {
    check(text == "👋 café\nsource", "Unicode caption must retain the user's text")
    let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap { $0.entities }
    check(entities.contains(MessageTextEntity(range: 0 ..< 7, type: .Bold)), "formatting spanning the removed URL must be clipped to the caption")
    check(entities.contains(MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 42))), "custom emoji must use shifted UTF-16 offsets")
    check(!entities.contains { $0.type == .Url }, "the removed URL must not leave an entity over caption text")
}
let noCaption = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: url)!, template: message(url), service: .tiktok).values.first!
if case let .success(messages) = noCaption, case let .message(text, attributes, _, _, _, _, _, _, _, _) = messages[0] {
    check(text == "source", "URL-only TikTok preview must show source without a blank line")
    let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap { $0.entities }
    check(entities == [MessageTextEntity(range: 0 ..< 6, type: .TextUrl(url: url))], "URL-only preview source must link to the original TikTok")
} else { check(false, "URL-only preview must succeed") }
let bareLinkAttributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: [
    MessageTextEntity(range: 0 ..< url.utf16.count, type: .Url),
    MessageTextEntity(range: 0 ..< url.utf16.count, type: .Bold)
])]
let bareLinkMedia = patchgramEnqueueDownloadedMedia([TelegramMediaImage(), video], using: message(url, attributes: bareLinkAttributes))!
if case let .message(text, attributes, _, _, _, _, _, _, _, _) = bareLinkMedia[0] {
    let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap { $0.entities }
    check(text == "source", "URL-only album must carry the source label")
    check(entities == [MessageTextEntity(range: 0 ..< 6, type: .TextUrl(url: url))], "removed URL formatting must not leak onto the source label")
}
if case let .message(text, attributes, _, _, _, _, _, _, _, _) = bareLinkMedia[1] {
    check(text.isEmpty && !attributes.contains { $0 is TextEntitiesMessageAttribute }, "album must not duplicate source text or entities")
}
let xURL = "https://x.com/user/status/123"
check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(xURL)]) != nil, "existing URL-only X support must remain")
let xPreview = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: xURL)!, template: message(xURL), service: .xPost).values.first!
if case let .success(messages) = xPreview, case let .message(_, attributes, _, _, _, _, _, _, _, _) = messages[0] {
    check(attributes.compactMap { $0 as? WebpagePreviewMessageAttribute }.first?.leadingPreview == false, "the TikTok placement override must not change X")
    check(patchgramShouldHideLinkPreviews(attributes: attributes), "ordinary X previews must still respect Hide Preview Links")
}
let encoder = PostboxEncoder()
OutgoingContentInfoMessageAttribute(flags: .patchgramForceLinkPreview).encode(encoder)
let restored = OutgoingContentInfoMessageAttribute(decoder: PostboxDecoder(values: encoder.values))
check(!patchgramShouldHideLinkPreviews(attributes: [restored]), "queued/offline preview override must survive attribute persistence")
TestPreviewNetwork.available = false
let unavailable = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: url)!, template: message(url + " текст"), service: .tiktok).values.first!
if case .failure(.previewUnavailable) = unavailable {} else { check(false, "an unavailable preview must not silently send the raw link") }
let atLimit = [message(url + " " + String(repeating: "a", count: 1017))]
let overLimit = [message(url + " " + String(repeating: "a", count: 1018))]
check(!PatchgramLinkDownloadManager.captionExceedsLimit(atLimit, maxLength: 1024), "caption limit must include exactly seven characters for newline and source")
check(PatchgramLinkDownloadManager.captionExceedsLimit(overLimit, maxLength: 1024), "oversized captions must be rejected before consuming the composer")
check(!PatchgramLinkDownloadManager.captionExceedsLimit(overLimit, maxLength: 2048), "premium caption allowance must use the actual account limit")
PatchgramRuntime.tikTokDownloadType = 1
check(!PatchgramLinkDownloadManager.captionExceedsLimit(overLimit, maxLength: 1024), "link-preview messages must retain the ordinary text allowance")
// Source-link preference is independent of retaining the user's caption.
PatchgramRuntime.tikTokSourceLink = false
PatchgramRuntime.tikTokDownloadType = 0
for (input, expected) in [(url, ""), (url + "\n  ", ""), (url + " подпись", "подпись")] {
    let result = patchgramEnqueueDownloadedMedia([video], using: message(input))!
    if case let .message(text, attributes, _, _, _, _, _, _, _, _) = result[0] {
        check(text == expected, "disabled source link must retain only the user's caption")
        let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap { $0.entities }
        check(!entities.contains { if case .TextUrl = $0.type { return true }; return false }, "disabled source link must not retain its text entity")
    }
}
check(!PatchgramLinkDownloadManager.captionExceedsLimit(overLimit, maxLength: 1024), "disabled source link must not consume caption allowance")
TestPreviewNetwork.available = true
let previewWithoutSource = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: url)!, template: message(url + " подпись"), service: .tiktok).values.first!
if case let .success(messages) = previewWithoutSource, case let .message(text, _, _, _, _, _, _, _, _, _) = messages[0] {
    check(text == "подпись", "disabled source link must preserve caption text in preview mode")
} else { check(false, "preview without source must succeed") }
let barePreviewWithoutSource = patchgramLinkPreviewMessages(context: AccountContext(), url: URL(string: url)!, template: message(url), service: .tiktok).values.first!
if case let .success(messages) = barePreviewWithoutSource, case let .message(text, _, _, _, _, _, _, _, _, _) = messages[0] {
    check(text == url, "URL-only preview still needs its original link when source label is disabled")
} else { check(false, "URL-only preview without source must succeed") }
PatchgramRuntime.tikTokSourceLink = true
if failures > 0 { exit(1) }
print("PASS: TikTok caption detection, source links, albums, preview placement and independent hide-preview policy")
