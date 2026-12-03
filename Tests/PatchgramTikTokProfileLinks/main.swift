import Foundation

var failures = 0
func check(_ value: @autoclosure () -> Bool, _ reason: String) {
    if !value() { failures += 1; print("FAIL: " + reason) }
}
func message(_ text: String, attributes: [MessageAttribute] = [], media: Media? = nil) -> EnqueueMessage {
    .message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: media.map { .standalone(media: $0) }, threadId: 7, replyToMessageId: 8, replyToStoryId: 9, localGroupingKey: nil, correlationId: 10, bubbleUpEmojiOrStickersets: [])
}
// Profile links are ordinary messages in both download and explicit-preview modes.
for mode: Int32 in [0, 1] {
    PatchgramRuntime.tikTokDownloadType = mode
    for profile in [
        "https://www.tiktok.com/@example",
        "https://www.tiktok.com/@example/",
        "https://www.tiktok.com/@example?lang=ru&is_from_webapp=1",
        "https://www.tiktok.com/@example#videos",
        "https://m.tiktok.com/@example",
        "https://www.tiktok.com/%40example",
        "https://www.tiktok.com/@example/live"
    ] {
        for text in [profile, profile + "\n" + String(repeating: "a", count: 1100)] {
            check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(text)]) == nil, "profile must use ordinary enqueue in mode \(mode): \(profile)")
            check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(text, media: TelegramMediaWebpage())]) == nil, "existing profile webpage must not become a media download")
        }
    }
    for post in [
        "https://www.tiktok.com/@example/video/1234567890123456789",
        "https://www.tiktok.com/@example/photo/1234567890123456789",
        "https://m.tiktok.com/v/1234567890123456789.html",
        "https://www.tiktok.com/t/ZN8SDyjsK/",
        "https://vm.tiktok.com/ZN8SDyjsK/",
        "https://vt.tiktok.com/ZN8SDyjsK/"
    ] {
        check(PatchgramLinkDownloadManager.matchLinkOnlyMessage([message(post)]) != nil, "supported posts and short links must still be intercepted in mode \(mode): \(post)")
    }
}
PatchgramRuntime.tikTokDownloadType = 0

if failures > 0 { exit(1) }
print("PASS: TikTok profiles remain ordinary messages in both modes; video/photo/mobile/short URLs retain interception")
