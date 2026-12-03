import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UIKit

import AccountContext
import Display
import ImageCompression
import PatchgramLegacyUI
import PhotoResources
import SwiftSignalKit
import TelegramCore

public enum PatchgramLinkDownloadService: Equatable {
    case tiktok
    case xPost
    // Any other site the Cobalt instance downloads from, by its product name (Downloader ▸ Other sites).
    case site(String)

    public var displayName: String {
        switch self {
        case .tiktok:
            return "TikTok"
        case .xPost:
            return "X"
        case let .site(name):
            return name
        }
    }

    // Each kind keeps its own switches: TikTok's under TikTok, every other site's under Other sites.
    public var sendsRichMessage: Bool {
        switch self {
        case .tiktok:
            return PatchgramRuntime.tikTokRichMessage
        case .site:
            return PatchgramRuntime.linkDownloadRichMessage
        case .xPost:
            return false
        }
    }

    public var showsSourceLink: Bool {
        switch self {
        case .site:
            return PatchgramRuntime.linkDownloadSourceLink
        default:
            return PatchgramRuntime.tikTokSourceLink
        }
    }
}

// "Auto" video quality (PatchgramSettings.linkDownloadVideoQuality == -1): the best quality that
// stays under the limit, found by stepping down this ladder.
public let patchgramAutoVideoQuality: Int32 = -1
private let patchgramAutoVideoSizeLimit: Int64 = 200 * 1000 * 1000
private let patchgramAutoVideoQualities = ["max", "1080", "720", "480", "360"]

// The sites "Other sites" downloads from: the services the Cobalt instance reports (`GET /` →
// `cobalt.services`, 11.7.1: bilibili, bluesky, dailymotion, facebook, instagram, loom, ok, pinterest,
// newgrounds, reddit, rutube, snapchat, soundcloud, streamable, tiktok, tumblr, twitch clips, twitter,
// vimeo, vk, youtube), by the hosts their links use. Product names, so not translated.
private let patchgramLinkDownloadSites: [(name: String, domains: [String])] = [
    ("YouTube", ["youtube.com", "youtu.be", "youtube-nocookie.com"]),
    ("Instagram", ["instagram.com", "ddinstagram.com"]),
    ("VK", ["vk.com", "vk.ru", "vkvideo.ru", "vk.video"]),
    ("X", ["x.com", "twitter.com", "vxtwitter.com", "fixvx.com"]),
    ("Reddit", ["reddit.com", "redd.it"]),
    ("Pinterest", ["pinterest.com", "pin.it"]),
    ("SoundCloud", ["soundcloud.com"]),
    ("Twitch", ["clips.twitch.tv", "twitch.tv"]),
    ("Vimeo", ["vimeo.com"]),
    ("Rutube", ["rutube.ru"]),
    ("OK", ["ok.ru"]),
    ("Facebook", ["facebook.com", "fb.watch"]),
    ("Bluesky", ["bsky.app"]),
    ("Bilibili", ["bilibili.com", "bilibili.tv", "b23.tv"]),
    ("Dailymotion", ["dailymotion.com", "dai.ly"]),
    ("Snapchat", ["snapchat.com"]),
    ("Streamable", ["streamable.com"]),
    ("Tumblr", ["tumblr.com"]),
    ("Loom", ["loom.com"]),
    ("Newgrounds", ["newgrounds.com"])
]

private func patchgramLinkDownloadSiteName(host: String) -> String? {
    return patchgramLinkDownloadSites.first(where: { site in
        site.domains.contains(where: { patchgramHost(host, belongsTo: $0) })
    })?.name
}

// What a tunnelled download is, from its file name: Cobalt names the file after what it serves
// (an audio-only download is `.mp3`/`.opus`/…, a picture post's single image a `.jpg`).
private func patchgramDownloadedItemKind(filename: String) -> PatchgramDownloadedItemKind {
    switch (filename as NSString).pathExtension.lowercased() {
    case "mp3", "m4a", "aac", "ogg", "oga", "opus", "wav", "flac", "weba":
        return .audio
    case "jpg", "jpeg", "png", "webp", "heic":
        return .photo
    default:
        return .video
    }
}

public struct PatchgramLinkDownloadState: Equatable {
    public let service: PatchgramLinkDownloadService
    public let total: Int
    public let completed: Int
    public let totalBytes: Int64
    public let receivedBytes: Int64
    // True while resolving a vt.kktiktok video preview ("Link preview" type) rather than downloading
    // the media; the in-chat panel shows an "Extracting preview" label in that phase.
    public var isPreview: Bool = false
    public var queuedCount: Int = 0
}

public enum PatchgramLinkDownloadError: Error {
    case alreadyInProgress
    case cancelled
    case captionTooLong
    case invalidResponse
    case noMedia
    case previewUnavailable
    case unsupported
    case tooLarge
    case unavailable

    public var displayText: String {
        switch self {
        case .alreadyInProgress:
            return patchgramLocalized("A media download is already running in this chat.")
        case .cancelled:
            return patchgramLocalized("Media download was cancelled.")
        case .captionTooLong:
            return patchgramLocalized("The TikTok caption is too long. Shorten the text and try again.")
        case .invalidResponse:
            return patchgramLocalized("The download service returned an invalid response.")
        case .noMedia:
            return patchgramLocalized("No downloadable media was found at this link.")
        case .previewUnavailable:
            return patchgramLocalized("The link preview could not be prepared. Please try again later.")
        case .unsupported:
            return patchgramLocalized("This link or media format is not supported.")
        case .tooLarge:
            return patchgramLocalized("The downloaded file is larger than your Telegram upload limit.")
        case .unavailable:
            return patchgramLocalized("The media could not be downloaded. Please try again later.")
        }
    }
}

private enum PatchgramDownloadedItemKind {
    case audio
    case photo
    case video
}

private struct PatchgramDownloadSource {
    let url: URL
    let filename: String
    let kind: PatchgramDownloadedItemKind
}

// What TikTok's public endpoints say about a video, for the downloaded video's caption.
// Every field is optional: the endpoint is best effort and may be unreachable where TikTok is blocked.
public struct PatchgramTikTokMetadata: Equatable {
    public var videoId: String?
    public var description: String?
    public var authorUsername: String?
}

private struct PatchgramTikTokOEmbedResponse: Decodable {
    let embed_product_id: String?
}

// The description and author on TikTok's official embed page (/embed/v2/<id>), which keeps its data
// as JSON in a `__FRONTITY_CONNECT_STATE__` script: source.data["/embed/v2/<id>"].videoData, with
// `itemInfos.text` and `authorInfos.uniqueId`. Looked up by shape rather than by the full path, so a
// renamed route key does not lose it.
private func patchgramTikTokEmbedVideoData(_ data: Data) -> (description: String?, authorUsername: String?)? {
    guard let html = String(data: data, encoding: .utf8),
          let markerRange = html.range(of: "id=\"__FRONTITY_CONNECT_STATE__\""),
          let openEnd = html[markerRange.upperBound...].range(of: ">"),
          let closeStart = html[openEnd.upperBound...].range(of: "</script>"),
          let json = try? JSONSerialization.jsonObject(with: Data(html[openEnd.upperBound ..< closeStart.lowerBound].utf8)) else {
        return nil
    }
    func findVideoData(_ value: Any, depth: Int) -> [String: Any]? {
        guard depth < 8 else {
            return nil
        }
        if let dictionary = value as? [String: Any] {
            if let videoData = dictionary["videoData"] as? [String: Any] {
                return videoData
            }
            for child in dictionary.values {
                if let found = findVideoData(child, depth: depth + 1) {
                    return found
                }
            }
        }
        return nil
    }
    guard let videoData = findVideoData(json, depth: 0) else {
        return nil
    }
    let description = (videoData["itemInfos"] as? [String: Any])?["text"] as? String
    let authorUsername = (videoData["authorInfos"] as? [String: Any])?["uniqueId"] as? String
    return (description, authorUsername)
}

private struct PatchgramCobaltResponse: Decodable {
    struct PickerItem: Decodable {
        let type: String?
        let url: String
        let filename: String?
    }

    struct ResponseError: Decodable {
        let code: String?
    }

    let status: String
    let url: String?
    let filename: String?
    let audio: String?
    let audioFilename: String?
    let picker: [PickerItem]?
    let error: ResponseError?
}

private final class PatchgramLinkDownloadOperation: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
    private let context: AccountContext
    private let service: PatchgramLinkDownloadService
    private let sourceURL: URL
    private let template: EnqueueMessage
    private let allowsRichMessage: Bool
    private let stateUpdated: (PatchgramLinkDownloadState) -> Void
    private let completed: (Result<[EnqueueMessage], PatchgramLinkDownloadError>) -> Void

    private let delegateQueue: OperationQueue
    private var session: URLSession!
    private var apiTask: URLSessionDataTask?
    private var sources: [PatchgramDownloadSource] = []
    private var sourceIndicesByTaskId: [Int: Int] = [:]
    private var receivedBytesByIndex: [Int: Int64] = [:]
    private var expectedBytesByIndex: [Int: Int64] = [:]
    private var mediaByIndex: [Int: EngineRawMedia] = [:]
    private var tasksByIndex: [Int: URLSessionDownloadTask] = [:]
    // Auto quality: the step of `patchgramAutoVideoQualities` this attempt asked for.
    private var autoQualityStep = 0
    private var finished = false
    private var metadataSession: URLSession?
    private var metadataCompletion: (() -> Void)?
    private(set) var tikTokMetadata: PatchgramTikTokMetadata?
    private var cacheLookupDisposable: Disposable?

    init(
        context: AccountContext,
        service: PatchgramLinkDownloadService,
        sourceURL: URL,
        template: EnqueueMessage,
        allowsRichMessage: Bool,
        stateUpdated: @escaping (PatchgramLinkDownloadState) -> Void,
        completed: @escaping (Result<[EnqueueMessage], PatchgramLinkDownloadError>) -> Void
    ) {
        self.context = context
        self.service = service
        self.sourceURL = sourceURL
        self.template = template
        self.allowsRichMessage = allowsRichMessage
        self.stateUpdated = stateUpdated
        self.completed = completed
        self.delegateQueue = OperationQueue()
        self.delegateQueue.maxConcurrentOperationCount = 1
        self.delegateQueue.qualityOfService = .userInitiated
        super.init()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30.0
        configuration.timeoutIntervalForResource = 30.0 * 60.0
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.waitsForConnectivity = true
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: self.delegateQueue)
    }

    deinit {
        self.session.invalidateAndCancel()
        self.metadataSession?.invalidateAndCancel()
        self.cacheLookupDisposable?.dispose()
    }

    func start() {
        self.publishState()

        if self.service == .tiktok {
            // The metadata also names the video for the sent-video cache, so it is fetched even
            // when the caption shows none of it.
            self.delegateQueue.addOperation { [weak self] in
                self?.fetchTikTokMetadata(completion: { [weak self] in
                    self?.sendCachedVideoOrDownload()
                })
            }
        } else {
            self.requestCobalt()
        }
    }

    // Resolves a short link (vm.tiktok.com/…) to the video page, names the video (from the page URL,
    // else oEmbed's `embed_product_id`), then reads the description and author from TikTok's official
    // embed page — oEmbed itself no longer carries either. Bounded by one overall deadline so a
    // blocked TikTok only delays the download, and runs entirely on `delegateQueue` like the rest of
    // the operation's state.
    private func fetchTikTokMetadata(completion: @escaping () -> Void) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5.0
        configuration.timeoutIntervalForResource = 6.0
        let session = URLSession(configuration: configuration, delegate: nil, delegateQueue: self.delegateQueue)
        self.metadataSession = session
        self.metadataCompletion = completion

        let delegateQueue = self.delegateQueue
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 7.0) { [weak self] in
            delegateQueue.addOperation {
                self?.finishTikTokMetadata()
            }
        }

        var metadata = PatchgramTikTokMetadata()
        let finish: () -> Void = { [weak self] in
            guard let self, self.metadataCompletion != nil else {
                return
            }
            self.tikTokMetadata = metadata
            self.finishTikTokMetadata()
        }
        let requestEmbedPage: (String) -> Void = { [weak self] videoId in
            guard let self, self.metadataCompletion != nil, let embedURL = URL(string: "https://www.tiktok.com/embed/v2/\(videoId)") else {
                finish()
                return
            }
            session.dataTask(with: embedURL, completionHandler: { data, response, _ in
                if let response = response as? HTTPURLResponse, response.statusCode == 200, let data, data.count <= 4 * 1024 * 1024, let embed = patchgramTikTokEmbedVideoData(data) {
                    if let description = embed.description.flatMap(patchgramSanitizedTikTokDescription) {
                        metadata.description = description
                    }
                    if let username = embed.authorUsername.flatMap(patchgramSanitizedTikTokUsername) {
                        metadata.authorUsername = username
                    }
                }
                finish()
            }).resume()
        }
        let requestPage: (URL) -> Void = { [weak self] pageURL in
            guard let self, self.metadataCompletion != nil else {
                return
            }
            metadata.videoId = patchgramTikTokPathItemId(pageURL)
            metadata.authorUsername = patchgramTikTokPathUsername(pageURL)
            if let videoId = metadata.videoId {
                requestEmbedPage(videoId)
                return
            }
            var components = URLComponents(string: "https://www.tiktok.com/oembed")!
            components.queryItems = [URLQueryItem(name: "url", value: patchgramTikTokCanonicalPageURLString(pageURL))]
            guard let oEmbedURL = components.url else {
                finish()
                return
            }
            var request = URLRequest(url: oEmbedURL)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            session.dataTask(with: request, completionHandler: { data, response, _ in
                if let response = response as? HTTPURLResponse, response.statusCode == 200, let data, data.count <= 256 * 1024, let oEmbed = try? JSONDecoder().decode(PatchgramTikTokOEmbedResponse.self, from: data), let videoId = oEmbed.embed_product_id, patchgramIsTikTokItemId(videoId) {
                    metadata.videoId = videoId
                    requestEmbedPage(videoId)
                } else {
                    finish()
                }
            }).resume()
        }

        if patchgramTikTokPathItemId(self.sourceURL) != nil {
            requestPage(self.sourceURL)
        } else {
            // A short link redirects to the video page; the redirect target is all that is needed.
            var request = URLRequest(url: self.sourceURL)
            request.httpMethod = "HEAD"
            session.dataTask(with: request, completionHandler: { [weak self] _, response, _ in
                guard let self else {
                    return
                }
                let resolvedURL = response?.url.flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil } ?? self.sourceURL
                requestPage(resolvedURL)
            }).resume()
        }
    }

    private func finishTikTokMetadata() {
        guard let completion = self.metadataCompletion else {
            return
        }
        self.metadataCompletion = nil
        self.metadataSession?.invalidateAndCancel()
        self.metadataSession = nil
        guard !self.finished else {
            return
        }
        completion()
    }

    // The key a downloaded TikTok video is cached under once sent: the video id when known, else the
    // link without its query. The same video sent again goes out as the file already on Telegram's
    // servers, with no download and no upload.
    private var tikTokReferenceHash: Data? {
        guard self.service == .tiktok else {
            return nil
        }
        let videoKey = self.tikTokMetadata?.videoId ?? patchgramTikTokCanonicalPageURLString(self.sourceURL)
        return Data(SHA256.hash(data: Data("patchgram-link-download:v1:tiktok:\(videoKey)".utf8)))
    }

    private func sendCachedVideoOrDownload() {
        guard !self.finished else {
            return
        }
        guard let referenceHash = self.tikTokReferenceHash else {
            self.requestCobalt()
            return
        }
        let delegateQueue = self.delegateQueue
        self.cacheLookupDisposable = (self.context.engine.messages.patchgramCachedSentFile(referenceHash: referenceHash)
        |> take(1)).start(next: { [weak self] result in
            delegateQueue.addOperation {
                guard let self, !self.finished else {
                    return
                }
                if let (file, message) = result, let messages = self.cachedVideoMessages(file: file, message: message._asMessage()) {
                    self.finished = true
                    self.session.finishTasksAndInvalidate()
                    self.completed(.success(messages))
                } else {
                    self.requestCobalt()
                }
            }
        })
    }

    private func cachedVideoMessages(file: TelegramMediaFile, message: EngineRawMessage) -> [EnqueueMessage]? {
        if self.allowsRichMessage, PatchgramRuntime.tikTokRichMessage, let richMessage = patchgramDownloadRichMessage(medias: [file], using: self.template, service: self.service, metadata: self.tikTokMetadata) {
            return [richMessage]
        }
        // A message reference, so an expired file reference is refreshed from that message.
        return patchgramEnqueueDownloadedMedia([.message(message: MessageReference(message), media: file)], using: self.template, metadata: self.tikTokMetadata, showsSource: self.service.showsSourceLink, maxCaptionLength: Int(self.context.userLimits.maxCaptionLength))
    }

    private func requestCobalt() {
        guard !self.finished else {
            return
        }
        guard let endpoint = URL(string: PatchgramMediaDownloadConfiguration.apiURLString), endpoint.scheme?.lowercased() == "https" else {
            self.fail(.unavailable)
            return
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30.0
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in PatchgramMediaDownloadConfiguration.requestHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let downloadMode: String
        switch PatchgramRuntime.linkDownloadMode {
        case 1:
            downloadMode = "audio"
        case 2:
            downloadMode = "mute"
        default:
            downloadMode = "auto"
        }
        let videoQuality: String
        if PatchgramRuntime.linkDownloadVideoQuality == patchgramAutoVideoQuality {
            videoQuality = patchgramAutoVideoQualities[min(self.autoQualityStep, patchgramAutoVideoQualities.count - 1)]
        } else {
            videoQuality = PatchgramRuntime.linkDownloadVideoQuality > 0 ? "\(PatchgramRuntime.linkDownloadVideoQuality)" : "max"
        }
        let audioFormat: String
        switch PatchgramRuntime.linkDownloadAudioFormat {
        case 1:
            audioFormat = "mp3"
        case 2:
            audioFormat = "opus"
        case 3:
            audioFormat = "ogg"
        case 4:
            audioFormat = "wav"
        default:
            audioFormat = "best"
        }
        var requestBody: [String: Any] = [
            "url": self.sourceURL.absoluteString,
            "downloadMode": downloadMode,
            "videoQuality": videoQuality,
            "audioFormat": audioFormat,
            // Only used when the sound is converted (an MP3/Opus/OGG choice); the best Cobalt allows.
            "audioBitrate": "320",
            "filenameStyle": "basic",
            "localProcessing": "disabled",
            "alwaysProxy": false,
            "disableMetadata": false,
            "allowH265": false
        ]
        if self.service == .tiktok {
            requestBody["tiktokFullAudio"] = true
        }
        // Other sites may answer with a direct link signed for the server's own address (Vimeo's
        // is refused from the phone with a 403), so their files always come through the tunnel.
        if case .site = self.service {
            requestBody["alwaysProxy"] = true
        }
        guard let body = try? JSONSerialization.data(withJSONObject: requestBody) else {
            self.fail(.invalidResponse)
            return
        }
        request.httpBody = body

        self.apiTask = self.session.dataTask(with: request, completionHandler: { [weak self] data, response, error in
            guard let self, !self.finished else {
                return
            }
            guard error == nil, let response = response as? HTTPURLResponse, response.statusCode == 200, let data, data.count <= 1024 * 1024 else {
                self.fail(.unavailable)
                return
            }
            guard let cobalt = try? JSONDecoder().decode(PatchgramCobaltResponse.self, from: data) else {
                self.fail(.invalidResponse)
                return
            }
            self.handleCobaltResponse(cobalt)
        })
        self.apiTask?.resume()
    }

    func cancel() {
        self.delegateQueue.addOperation { [weak self] in
            self?.metadataCompletion = nil
            self?.metadataSession?.invalidateAndCancel()
            self?.fail(.cancelled)
        }
    }

    private func handleCobaltResponse(_ response: PatchgramCobaltResponse) {
        switch response.status {
        case "tunnel", "redirect":
            guard let urlString = response.url, let url = patchgramValidatedHTTPSURL(urlString) else {
                self.fail(.invalidResponse)
                return
            }
            let filename = patchgramSafeFilename(response.filename, fallback: PatchgramRuntime.linkDownloadMode == 1 ? "audio.mp3" : "video.mp4")
            self.startDownloads([PatchgramDownloadSource(url: url, filename: filename, kind: patchgramDownloadedItemKind(filename: filename))])
        case "picker":
            guard let picker = response.picker, !picker.isEmpty, picker.count <= 50 else {
                self.fail(.noMedia)
                return
            }
            var sources: [PatchgramDownloadSource] = []
            for (index, item) in picker.enumerated() {
                guard let url = patchgramValidatedHTTPSURL(item.url) else {
                    self.fail(.invalidResponse)
                    return
                }
                let kind: PatchgramDownloadedItemKind
                switch item.type?.lowercased() {
                case "photo", "image":
                    kind = .photo
                case "video", "gif":
                    kind = .video
                default:
                    self.fail(.unsupported)
                    return
                }
                let fallback: String
                switch kind {
                case .audio:
                    fallback = "tiktok-audio.mp3"
                case .photo:
                    fallback = "tiktok-\(index + 1).jpg"
                case .video:
                    fallback = "tiktok-\(index + 1).mp4"
                }
                sources.append(PatchgramDownloadSource(url: url, filename: patchgramSafeFilename(item.filename, fallback: fallback), kind: kind))
            }
            if let audioURLString = response.audio {
                guard let audioURL = patchgramValidatedHTTPSURL(audioURLString) else {
                    self.fail(.invalidResponse)
                    return
                }
                sources.append(PatchgramDownloadSource(
                    url: audioURL,
                    filename: patchgramSafeFilename(response.audioFilename, fallback: "tiktok-audio.mp3"),
                    kind: .audio
                ))
            }
            self.startDownloads(sources)
        case "error":
            if response.error?.code == "error.api.link.unsupported" || response.error?.code == "error.api.link.invalid" {
                self.fail(.unsupported)
            } else {
                self.fail(.unavailable)
            }
        default:
            self.fail(.unsupported)
        }
    }

    private func startDownloads(_ sources: [PatchgramDownloadSource]) {
        guard !sources.isEmpty else {
            self.fail(.noMedia)
            return
        }
        self.sources = sources
        self.publishState()
        for (index, source) in sources.enumerated() {
            var request = URLRequest(url: source.url)
            request.timeoutInterval = 30.0 * 60.0
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            if patchgramIsCobaltURL(source.url) {
                for (name, value) in PatchgramMediaDownloadConfiguration.requestHeaders {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }
            let task = self.session.downloadTask(with: request)
            self.tasksByIndex[index] = task
            self.sourceIndicesByTaskId[task.taskIdentifier] = index
            self.receivedBytesByIndex[index] = 0
            self.expectedBytesByIndex[index] = 0
            task.resume()
        }
    }

    // Auto quality: a single video bigger than the limit is dropped as soon as its size is known and
    // asked for again one step lower; the lowest step is kept whatever its size.
    private func retryAtLowerQualityIfTooLarge(expectedBytes: Int64) -> Bool {
        guard PatchgramRuntime.linkDownloadVideoQuality == patchgramAutoVideoQuality,
              PatchgramRuntime.linkDownloadMode != 1,
              expectedBytes > patchgramAutoVideoSizeLimit,
              self.sources.count == 1, self.sources[0].kind == .video,
              self.autoQualityStep + 1 < patchgramAutoVideoQualities.count else {
            return false
        }
        self.autoQualityStep += 1
        let tasks = Array(self.tasksByIndex.values)
        self.sources = []
        self.sourceIndicesByTaskId = [:]
        self.tasksByIndex = [:]
        self.receivedBytesByIndex = [:]
        self.expectedBytesByIndex = [:]
        self.mediaByIndex = [:]
        for task in tasks {
            task.cancel()
        }
        self.publishState()
        self.requestCobalt()
        return true
    }

    private var maximumFileSize: Int64 {
        let gibibyte: Int64 = 1024 * 1024 * 1024
        return (self.context.isPremium ? 4 : 2) * gibibyte - 1
    }

    private func publishState() {
        let receivedBytes = self.receivedBytesByIndex.values.reduce(0, +)
        let hasCompleteSizeEstimate = !self.sources.isEmpty && self.expectedBytesByIndex.count == self.sources.count && self.expectedBytesByIndex.values.allSatisfy { $0 > 0 }
        let totalBytes = hasCompleteSizeEstimate ? self.expectedBytesByIndex.values.reduce(0, +) : 0
        self.stateUpdated(PatchgramLinkDownloadState(
            service: self.service,
            total: self.sources.count,
            completed: self.mediaByIndex.count,
            totalBytes: totalBytes,
            receivedBytes: totalBytes > 0 ? min(receivedBytes, totalBytes) : receivedBytes
        ))
    }

    private func fail(_ error: PatchgramLinkDownloadError) {
        guard !self.finished else {
            return
        }
        self.finished = true
        self.apiTask?.cancel()
        self.session.invalidateAndCancel()
        self.completed(.failure(error))
    }

    private func succeedIfComplete() {
        guard !self.finished, self.mediaByIndex.count == self.sources.count else {
            return
        }
        let medias = (0 ..< self.sources.count).compactMap { self.mediaByIndex[$0] }
        guard medias.count == self.sources.count else {
            self.fail(.invalidResponse)
            return
        }
        let messages: [EnqueueMessage]
        if self.allowsRichMessage, self.service.sendsRichMessage, let richMessage = patchgramDownloadRichMessage(medias: medias, using: self.template, service: self.service, metadata: self.tikTokMetadata) {
            messages = [richMessage]
        } else {
            let maxCaptionLength = Int(self.context.userLimits.maxCaptionLength)
            guard let captioned = patchgramEnqueueDownloadedMedia(medias.map { .standalone(media: $0) }, using: self.template, metadata: self.tikTokMetadata, showsSource: self.service.showsSourceLink, maxCaptionLength: maxCaptionLength) else {
                self.fail(.invalidResponse)
                return
            }
            messages = captioned
        }
        self.finished = true
        self.session.finishTasksAndInvalidate()
        self.completed(.success(messages))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard !self.finished, let index = self.sourceIndicesByTaskId[downloadTask.taskIdentifier] else {
            return
        }
        // A tunnel that muxes or converts on the fly sends no Content-Length, only Cobalt's own
        // estimate (about 10% above the real size).
        var expectedBytes = totalBytesExpectedToWrite
        if expectedBytes <= 0, let value = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Estimated-Content-Length"), let estimate = Int64(value), estimate > 0 {
            expectedBytes = estimate
        }
        if self.retryAtLowerQualityIfTooLarge(expectedBytes: expectedBytes) {
            return
        }
        if totalBytesExpectedToWrite > self.maximumFileSize {
            self.fail(.tooLarge)
            return
        }
        self.receivedBytesByIndex[index] = totalBytesWritten
        if expectedBytes > 0 {
            self.expectedBytesByIndex[index] = expectedBytes
        }
        self.publishState()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !self.finished, let index = self.sourceIndicesByTaskId.removeValue(forKey: downloadTask.taskIdentifier), index < self.sources.count else {
            return
        }
        guard downloadTask.response?.url?.scheme?.lowercased() == "https" else {
            self.fail(.invalidResponse)
            return
        }
        let source = self.sources[index]
        do {
            let fileSize = try patchgramFileSize(location)
            guard fileSize <= self.maximumFileSize else {
                self.fail(.tooLarge)
                return
            }
            let media = try patchgramDownloadedMedia(
                context: self.context,
                source: source,
                temporaryURL: location,
                mimeType: downloadTask.response?.mimeType,
                fileSize: fileSize,
                pageURL: self.sourceURL
            )
            self.receivedBytesByIndex[index] = fileSize
            if (self.expectedBytesByIndex[index] ?? 0) <= 0 {
                self.expectedBytesByIndex[index] = fileSize
            }
            if self.sources.count == 1, let file = media as? TelegramMediaFile, file.isVideo, let referenceHash = self.tikTokReferenceHash {
                PatchgramSentMediaCache.register(resourceId: file.resource.id, referenceHash: referenceHash)
            }
            self.mediaByIndex[index] = media
            self.publishState()
            self.succeedIfComplete()
        } catch {
            self.fail(.unsupported)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !self.finished, error != nil, self.sourceIndicesByTaskId[task.taskIdentifier] != nil else {
            return
        }
        self.sourceIndicesByTaskId.removeValue(forKey: task.taskIdentifier)
        self.fail(.unavailable)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Pin the downloader's own host; the downloaded-media CDN hosts (tiktok, x.com, …) fall through to
        // default system validation inside evaluate(_:).
        let (disposition, credential) = PatchgramEndpointPolicy.evaluate(challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if request.url?.scheme?.lowercased() == "https" {
            var request = request
            if let url = request.url, !patchgramIsCobaltURL(url) {
                request.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            completionHandler(request)
        } else {
            completionHandler(nil)
            self.fail(.invalidResponse)
        }
    }
}

public final class PatchgramLinkDownloadManager {
    public static let shared = PatchgramLinkDownloadManager()

    private struct ChatKey: Hashable {
        let accountId: EnginePeer.Id
        let peerId: EnginePeer.Id
    }

    private var pending: [ChatKey: [() -> Void]] = [:]
    private var activeIds: [ChatKey: UUID] = [:]
    private var operations: [ChatKey: PatchgramLinkDownloadOperation] = [:]
    private var previewDisposables: [ChatKey: MetaDisposable] = [:]
    private var states: [ChatKey: PatchgramLinkDownloadState] = [:]
    private let statesPromise = ValuePromise<[ChatKey: PatchgramLinkDownloadState]>([:], ignoreRepeated: true)

    private init() {
        patchgramCleanOldLinkDownloads()
    }

    public func state(for peerId: EnginePeer.Id, accountId: EnginePeer.Id) -> Signal<PatchgramLinkDownloadState?, NoError> {
        let key = ChatKey(accountId: accountId, peerId: peerId)
        return self.statesPromise.get()
        |> map { $0[key] }
        |> distinctUntilChanged
    }

    @discardableResult
    public func start(
        context: AccountContext,
        peerId: EnginePeer.Id,
        service: PatchgramLinkDownloadService,
        url: URL,
        template: EnqueueMessage,
        completion: @escaping (Result<[EnqueueMessage], PatchgramLinkDownloadError>) -> Void
    ) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        if Self.captionExceedsLimit([template], maxLength: Int(context.userLimits.maxCaptionLength)) {
            completion(.failure(.captionTooLong))
            return false
        }
        let key = ChatKey(accountId: context.account.peerId, peerId: peerId)
        if self.activeIds[key] != nil {
            self.pending[key, default: []].append { [weak self] in
                self?.start(context: context, peerId: peerId, service: service, url: url, template: template, completion: completion)
            }
            self.publishStates()
            return true
        }
        let id = UUID()
        self.activeIds[key] = id

        let operation = PatchgramLinkDownloadOperation(
            context: context,
            service: service,
            sourceURL: url,
            template: template,
            // Secret chats have no rich messages.
            allowsRichMessage: peerId.namespace != Namespaces.Peer.SecretChat,
            stateUpdated: { [weak self] state in
                DispatchQueue.main.async {
                    guard let self, self.activeIds[key] == id else {
                        return
                    }
                    self.states[key] = state
                    self.publishStates()
                }
            },
            completed: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.activeIds[key] == id else {
                        return
                    }
                    self.operations.removeValue(forKey: key)
                    // A site from "Other sites" that refuses the server (Reddit, SoundCloud, Vimeo, a
                    // private post, …) is no reason to lose the message: the link goes out as it was
                    // written. TikTok keeps its error, where a download is what the switch promises.
                    if case .site = service, case let .failure(error) = result, error != .cancelled {
                        completion(.success([template]))
                    } else {
                        completion(result)
                    }
                    self.finish(key: key, id: id)
                }
            }
        )
        self.operations[key] = operation
        self.states[key] = PatchgramLinkDownloadState(service: service, total: 0, completed: 0, totalBytes: 0, receivedBytes: 0)
        self.publishStates()
        operation.start()
        return true
    }

    // TikTok "Link preview" type. Publishes a preview-phase state (so the in-chat panel shows while the
    // vt.kktiktok webpage preview is being resolved), resolves the preview, then clears the state and
    // hands the ready-to-send messages back through `completion`. Cancelling aborts the send.
    @discardableResult
    public func startPreview(
        context: AccountContext,
        peerId: EnginePeer.Id,
        service: PatchgramLinkDownloadService,
        url: URL,
        template: EnqueueMessage,
        completion: @escaping (Result<[EnqueueMessage], PatchgramLinkDownloadError>) -> Void
    ) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        let key = ChatKey(accountId: context.account.peerId, peerId: peerId)
        if self.activeIds[key] != nil {
            self.pending[key, default: []].append { [weak self] in
                self?.startPreview(context: context, peerId: peerId, service: service, url: url, template: template, completion: completion)
            }
            self.publishStates()
            return true
        }
        let id = UUID()
        self.activeIds[key] = id
        self.states[key] = PatchgramLinkDownloadState(service: service, total: 0, completed: 0, totalBytes: 0, receivedBytes: 0, isPreview: true)
        self.publishStates()
        let disposable = MetaDisposable()
        self.previewDisposables[key] = disposable
        disposable.set((patchgramLinkPreviewMessages(context: context, url: url, template: template, service: service)
        |> deliverOnMainQueue).start(next: { [weak self, weak disposable] result in
            guard let self, let disposable, self.previewDisposables[key] === disposable, self.activeIds[key] == id else {
                return
            }
            self.previewDisposables.removeValue(forKey: key)?.dispose()
            completion(result)
            self.finish(key: key, id: id)
        }))
        return true
    }

    public func cancel(peerId: EnginePeer.Id, accountId: EnginePeer.Id) {
        dispatchPrecondition(condition: .onQueue(.main))
        let key = ChatKey(accountId: accountId, peerId: peerId)
        self.pending.removeValue(forKey: key)
        // Invalidate ownership before cancellation reaches the URLSession delegate queue.
        // A success already posted to main must not send a cancelled download.
        self.activeIds.removeValue(forKey: key)
        self.operations.removeValue(forKey: key)?.cancel()
        self.previewDisposables.removeValue(forKey: key)?.dispose()
        self.states.removeValue(forKey: key)
        self.publishStates()
    }

    private func finish(key: ChatKey, id: UUID) {
        guard self.activeIds[key] == id else {
            return
        }
        self.activeIds.removeValue(forKey: key)
        self.states.removeValue(forKey: key)
        if var jobs = self.pending.removeValue(forKey: key), !jobs.isEmpty {
            let next = jobs.removeFirst()
            if !jobs.isEmpty {
                self.pending[key] = jobs
            }
            next()
        } else {
            self.publishStates()
        }
    }

    private func publishStates() {
        var states = self.states
        for key in states.keys {
            states[key]?.queuedCount = self.pending[key]?.count ?? 0
        }
        self.statesPromise.set(states)
    }

    public static func matchLinkOnlyMessage(_ messages: [EnqueueMessage]) -> (message: EnqueueMessage, url: URL, service: PatchgramLinkDownloadService)? {
        guard messages.count == 1, case let .message(text, _, _, mediaReference, _, _, _, _, _, _) = messages[0] else {
            return nil
        }
        if let mediaReference, !(mediaReference.media is TelegramMediaWebpage) {
            return nil
        }
        guard let input = patchgramLeadingLinkInput(text), let host = input.url.host?.lowercased() else {
            return nil
        }
        let url = input.url

        let service: PatchgramLinkDownloadService
        if patchgramHost(host, belongsTo: "tiktok.com") {
            guard PatchgramRuntime.downloadTikTokFromLink, !patchgramTikTokIsProfileURL(url) else {
                return nil
            }
            service = .tiktok
        } else if (patchgramHost(host, belongsTo: "x.com") || patchgramHost(host, belongsTo: "twitter.com")) && PatchgramRuntime.instantViewForXPost && input.captionRange.isEmpty {
            service = .xPost
        } else if PatchgramRuntime.linkDownloadOtherSites, let name = patchgramLinkDownloadSiteName(host: host) {
            // A bare site address (youtube.com/) has nothing to download; Cobalt answers it with an
            // error, which leaves the link unsent — so only a link with a path is taken.
            guard url.path.count > 1 || url.query != nil else {
                return nil
            }
            service = .site(name)
        } else {
            return nil
        }
        return (messages[0], url, service)
    }

    public static func captionExceedsLimit(_ messages: [EnqueueMessage], maxLength: Int) -> Bool {
        guard PatchgramRuntime.tikTokDownloadType == 0,
              let match = Self.matchLinkOnlyMessage(messages), match.service == .tiktok,
              case let .message(text, attributes, _, _, _, _, _, _, _, _) = match.message,
              let caption = patchgramTikTokCaption(text: text, attributes: attributes) else { return false }
        return caption.text.count > maxLength
    }
}

private func patchgramHost(_ host: String, belongsTo domain: String) -> Bool {
    return host == domain || host.hasSuffix(".\(domain)")
}

private func patchgramIsCobaltURL(_ url: URL) -> Bool {
    guard let cobaltURL = URL(string: PatchgramMediaDownloadConfiguration.apiURLString), let cobaltHost = cobaltURL.host?.lowercased() else {
        return false
    }
    return url.host?.lowercased() == cobaltHost
}

private func patchgramValidatedHTTPSURL(_ value: String) -> URL? {
    guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.host?.isEmpty == false else {
        return nil
    }
    return url
}

// The leading link is delimited by whitespace. Everything after it is user text,
// including subsequent lines; do not intercept a URL embedded inside ordinary prose.
private func patchgramLeadingLinkInput(_ text: String) -> (url: URL, captionRange: Range<String.Index>)? {
    guard let start = text.firstIndex(where: { !$0.isWhitespace }) else { return nil }
    let linkEnd = text[start...].firstIndex(where: { $0.isWhitespace }) ?? text.endIndex
    guard let url = patchgramValidatedHTTPSURL(String(text[start ..< linkEnd])) else { return nil }
    let captionStart = text[linkEnd...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
    var captionEnd = text.endIndex
    while captionEnd > captionStart, text[text.index(before: captionEnd)].isWhitespace {
        captionEnd = text.index(before: captionEnd)
    }
    return (url, captionStart ..< captionEnd)
}

// Source is a text-link, not a visible copy of the URL. Entity offsets are UTF-16,
// as required by Telegram; formatting and custom emoji in the user's text survive.
//
// With metadata (downloaded videos only) the caption is, line by line: the user's own text, the
// video's description as a quote, then "@author · source". The description is the one part that
// gives way when the whole would exceed the caption limit.
private func patchgramTikTokCaption(text: String, attributes: [EngineMessage.Attribute], metadata: PatchgramTikTokMetadata? = nil, showsSource: Bool = PatchgramRuntime.tikTokSourceLink, maxLength: Int? = nil) -> (text: String, entities: [MessageTextEntity])? {
    guard let input = patchgramLeadingLinkInput(text) else { return nil }
    let caption = String(text[input.captionRange])
    var description = PatchgramRuntime.tikTokDescription ? metadata?.description : nil
    let authorUsername = PatchgramRuntime.tikTokAuthor ? metadata?.authorUsername : nil
    guard showsSource || !caption.isEmpty || description != nil || authorUsername != nil else { return nil }

    var footer: [(text: String, url: String)] = []
    if let authorUsername {
        footer.append(("@" + authorUsername, "https://www.tiktok.com/@" + authorUsername))
    }
    if showsSource {
        footer.append(("source", input.url.absoluteString))
    }
    let footerText = footer.map(\.text).joined(separator: " · ")

    if let maxLength, let currentDescription = description {
        let fixedLength = caption.count + footerText.count + 2
        let available = maxLength - fixedLength
        if currentDescription.count > available {
            description = available >= 24 ? String(currentDescription.prefix(available - 1)) + "…" : nil
        }
    }

    var result = ""
    var entities: [MessageTextEntity] = []
    func appendLine(_ line: String) -> Int {
        if !result.isEmpty {
            result += "\n"
        }
        let offset = (result as NSString).length
        result += line
        return offset
    }

    if !caption.isEmpty {
        let captionOffset = appendLine(caption)
        let offset = text[..<input.captionRange.lowerBound].utf16.count
        let captionLength = caption.utf16.count
        for attribute in attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                for entity in attribute.entities {
                    let lower = max(entity.range.lowerBound, offset)
                    let upper = min(entity.range.upperBound, offset + captionLength)
                    if lower < upper {
                        entities.append(MessageTextEntity(range: (lower - offset + captionOffset) ..< (upper - offset + captionOffset), type: entity.type))
                    }
                }
            }
        }
    }
    if let description {
        let descriptionOffset = appendLine(description)
        let descriptionLength = (description as NSString).length
        entities.append(MessageTextEntity(range: descriptionOffset ..< (descriptionOffset + descriptionLength), type: .BlockQuote(isCollapsed: description.count > 200)))
    }
    if !footer.isEmpty {
        var offset = appendLine(footerText)
        for (index, part) in footer.enumerated() {
            if index != 0 {
                offset += (" · " as NSString).length
            }
            let length = (part.text as NSString).length
            entities.append(MessageTextEntity(range: offset ..< (offset + length), type: .TextUrl(url: part.url)))
            offset += length
        }
    }
    return (result, entities)
}

// The numeric video / photo-post id in a TikTok page URL (…/video/<id>, …/photo/<id>, and the
// mobile redirect target m.tiktok.com/v/<id>.html).
private func patchgramTikTokPathItemId(_ url: URL) -> String? {
    guard let host = url.host?.lowercased(), patchgramHost(host, belongsTo: "tiktok.com") else { return nil }
    let components = url.path.split(separator: "/").map(String.init)
    guard let index = components.firstIndex(where: { $0 == "video" || $0 == "photo" || $0 == "v" }), index + 1 < components.count else { return nil }
    var id = components[index + 1]
    if components[index] == "v" {
        guard id.hasSuffix(".html") else { return nil }
        id = String(id.dropLast(5))
    }
    return patchgramIsTikTokItemId(id) ? id : nil
}

private func patchgramIsTikTokItemId(_ value: String) -> Bool {
    return !value.isEmpty && value.count <= 32 && value.allSatisfy { $0.isASCII && $0.isNumber }
}

// Profile pages and their tabs should be sent normally, without entering either media mode.
private func patchgramTikTokIsProfileURL(_ url: URL) -> Bool {
    guard let firstComponent = url.path.split(separator: "/").first, firstComponent.hasPrefix("@") else {
        return false
    }
    return patchgramTikTokPathItemId(url) == nil
}

private func patchgramTikTokPathUsername(_ url: URL) -> String? {
    guard let host = url.host?.lowercased(), patchgramHost(host, belongsTo: "tiktok.com") else { return nil }
    guard let component = url.path.split(separator: "/").first(where: { $0.hasPrefix("@") }) else { return nil }
    return patchgramSanitizedTikTokUsername(String(component.dropFirst()))
}

private func patchgramTikTokCanonicalPageURLString(_ url: URL) -> String {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
    components.query = nil
    components.fragment = nil
    return components.url?.absoluteString ?? url.absoluteString
}

private func patchgramSanitizedTikTokUsername(_ value: String) -> String? {
    let username = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !username.isEmpty, username.count <= 64, username.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }) else { return nil }
    return username
}

private func patchgramSanitizedTikTokDescription(_ value: String) -> String? {
    let scalars = value.unicodeScalars.filter { scalar in
        scalar == "\n" || !CharacterSet.controlCharacters.contains(scalar)
    }
    let description = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !description.isEmpty else { return nil }
    return String(description.prefix(4000))
}

// Patchgram TikTok "Link preview" download type. Extracts the video id from a TikTok URL and fronts it
// through vt.kktiktok.com, which Telegram can resolve into an inline video preview. Returns nil when no
// id can be extracted (e.g. a bare profile link).
private func patchgramTikTokPreviewURLString(from url: URL) -> String? {
    let components = url.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
    if let idx = components.firstIndex(where: { $0 == "video" || $0 == "photo" }), idx + 1 < components.count {
        let id = components[idx + 1]
        if !id.isEmpty {
            return "https://vt.kktiktok.com/\(id)"
        }
    }
    if let last = components.last, !last.hasPrefix("@"), last != "video", last != "photo" {
        return "https://vt.kktiktok.com/\(last)"
    }
    return nil
}

// The URL to front the original link through so Telegram resolves a rich preview: TikTok via
// vt.kktiktok.com, X/Twitter via fixupx.com (Instant View). nil when no preview URL applies.
private func patchgramLinkPreviewURLString(from url: URL, service: PatchgramLinkDownloadService) -> String? {
    switch service {
    case .site:
        return nil
    case .tiktok:
        return patchgramTikTokPreviewURLString(from: url)
    case .xPost:
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = "https"
        components.host = "fixupx.com"
        components.port = nil
        return components.url?.absoluteString
    }
}

// Builds the outgoing message for a "link preview" type: the original link as the message text plus a
// fully loaded webpage preview resolved from the service's front URL. A missing or timed-out preview is
// reported as an error so the original link is never sent by itself as an accidental fallback.
public func patchgramLinkPreviewMessages(context: AccountContext, url: URL, template: EnqueueMessage, service: PatchgramLinkDownloadService) -> Signal<Result<[EnqueueMessage], PatchgramLinkDownloadError>, NoError> {
    guard let previewURLString = patchgramLinkPreviewURLString(from: url, service: service) else {
        return .single(.failure(.unsupported))
    }
    let loadedPreviewSignal = webpagePreview(account: context.account, urls: [previewURLString])
    |> filter { result in
        guard case let .result(value) = result, let value else {
            return false
        }
        if case .Loaded = value.webpage.content {
            return true
        } else {
            return false
        }
    }
    let previewSignal = (loadedPreviewSignal
    |> then(.single(.result(nil))))
    |> take(1)
    |> timeout(15.0, queue: Queue.mainQueue(), alternate: .single(.result(nil)))

    return previewSignal
    |> map { result -> Result<[EnqueueMessage], PatchgramLinkDownloadError> in
        guard case let .result(value) = result, let webpage = value?.webpage, case .Loaded = webpage.content else {
            return .failure(.previewUnavailable)
        }
        guard case let .message(text, attributes, inlineStickers, _, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets) = template else {
            return .failure(.unsupported)
        }
        let caption = service == .tiktok ? patchgramTikTokCaption(text: text, attributes: attributes) : nil
        var newAttributes = attributes.filter {
            !($0 is WebpagePreviewMessageAttribute) && !(service == .tiktok && $0 is OutgoingContentInfoMessageAttribute) && !(caption != nil && $0 is TextEntitiesMessageAttribute)
        }
        if service == .tiktok {
            var flags: OutgoingContentInfoFlags = [.patchgramForceLinkPreview]
            for attribute in attributes {
                if let attribute = attribute as? OutgoingContentInfoMessageAttribute {
                    flags.formUnion(attribute.flags)
                }
            }
            flags.remove(.disableLinkPreviews)
            newAttributes.append(OutgoingContentInfoMessageAttribute(flags: flags))
        }
        if let caption {
            newAttributes.append(TextEntitiesMessageAttribute(entities: caption.entities))
        }
        newAttributes.append(WebpagePreviewMessageAttribute(leadingPreview: service == .tiktok, forceLargeMedia: true, isManuallyAdded: true, isSafe: false))
        return .success([.message(
            text: caption?.text ?? text,
            attributes: newAttributes,
            inlineStickers: inlineStickers,
            mediaReference: .standalone(media: webpage),
            threadId: threadId,
            replyToMessageId: replyToMessageId,
            replyToStoryId: replyToStoryId,
            localGroupingKey: localGroupingKey,
            correlationId: correlationId,
            bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets
        )])
    }
}

private func patchgramSafeFilename(_ value: String?, fallback: String) -> String {
    let candidate = ((value ?? "") as NSString).lastPathComponent
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\u{0000}", with: "")
    if candidate.isEmpty {
        return fallback
    }
    return String(candidate.prefix(160))
}

private func patchgramFileSize(_ url: URL) throws -> Int64 {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let number = attributes[.size] as? NSNumber else {
        throw PatchgramLinkDownloadError.invalidResponse
    }
    return number.int64Value
}

private func patchgramLinkDownloadsDirectory() throws -> URL {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("PatchgramLinkDownloads", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func patchgramPersistentDownloadURL(filename: String) throws -> URL {
    return try patchgramLinkDownloadsDirectory().appendingPathComponent("\(UUID().uuidString)-\(filename)")
}

private func patchgramDownloadedMedia(
    context: AccountContext,
    source: PatchgramDownloadSource,
    temporaryURL: URL,
    mimeType: String?,
    fileSize: Int64,
    pageURL: URL
) throws -> EngineRawMedia {
    let randomId = Int64.random(in: Int64.min ... Int64.max)
    switch source.kind {
    case .audio:
        let targetURL = try patchgramPersistentDownloadURL(filename: source.filename)
        try FileManager.default.moveItem(at: temporaryURL, to: targetURL)
        let asset = AVURLAsset(url: targetURL)
        let durationValue = asset.duration.seconds
        let duration = durationValue.isFinite && durationValue > 0.0 ? Int(durationValue.rounded()) : 0
        // Cobalt writes the track's title and artist into the file; the cover it leaves out, so it
        // comes from the site's oEmbed (SoundCloud and YouTube answer it without a key). Read before
        // the file moves into the media box.
        let tags = patchgramAudioTags(asset: asset)
        let oEmbed = (tags.artwork == nil || tags.artist == nil) ? patchgramAudioOEmbed(pageURL: pageURL) : nil
        let resource = LocalFileMediaResource(fileId: randomId, size: fileSize)
        context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: targetURL.path)
        let fileTitle = (source.filename as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = tags.title ?? oEmbed?.title ?? (fileTitle.isEmpty ? nil : fileTitle)
        let performer = tags.artist ?? oEmbed?.author
        let attributes: [TelegramMediaFileAttribute] = [
            .FileName(fileName: source.filename),
            .Audio(isVoice: false, duration: duration, title: title, performer: performer, waveform: nil)
        ]
        var previewRepresentations: [TelegramMediaImageRepresentation] = []
        if let coverData = tags.artwork ?? oEmbed?.thumbnailURL.flatMap(patchgramFetchSmallData), let cover = patchgramAudioCoverThumbnail(coverData) {
            let coverId = Int64.random(in: Int64.min ... Int64.max)
            if let coverURL = try? patchgramPersistentDownloadURL(filename: "cover-\(coverId).jpg"), (try? cover.data.write(to: coverURL, options: .atomic)) != nil {
                let coverResource = LocalFileReferenceMediaResource(localFilePath: coverURL.path, randomId: coverId)
                context.engine.resources.storeResourceData(id: EngineMediaResource.Id(coverResource.id), data: cover.data, synchronous: true)
                previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: cover.dimensions, resource: coverResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
        }
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: previewRepresentations,
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: patchgramAudioMimeType(responseMimeType: mimeType, filename: source.filename),
            size: fileSize,
            attributes: attributes,
            alternativeRepresentations: []
        )
    case .photo:
        let (data, dimensions) = try patchgramNormalizedJPEG(from: temporaryURL)
        // The same shape MessageShotScreen sends a rendered image with, which draws correctly: a
        // file on disk behind a reference resource, seeded into the media box before the message is
        // enqueued. A media-box-only resource left the sender's own bubble showing a partly drawn
        // picture for good, while the upload — carrying the file, not the bubble's idea of it —
        // arrived intact everywhere else.
        let targetURL = try patchgramPersistentDownloadURL(filename: (source.filename as NSString).deletingPathExtension + ".jpg")
        try data.write(to: targetURL, options: .atomic)
        let resource = LocalFileReferenceMediaResource(localFilePath: targetURL.path, randomId: randomId)
        // Synchronously: the message is enqueued as soon as this returns, and a bubble that reaches
        // a half-written file decodes it as far as it goes and keeps that — a photo cut off partway
        // with nothing below. The upload, running later against the finished file, sends the whole
        // image, so every other client shows it correctly and only the sender sees the damage.
        context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data, synchronous: true)
        let representation = TelegramMediaImageRepresentation(
            dimensions: dimensions,
            resource: resource,
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        return TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: randomId),
            representations: [representation],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    case .video:
        let targetURL = try patchgramPersistentDownloadURL(filename: source.filename)
        try FileManager.default.moveItem(at: temporaryURL, to: targetURL)
        let asset = AVURLAsset(url: targetURL)
        let durationValue = asset.duration.seconds
        let duration = durationValue.isFinite && durationValue > 0.0 ? durationValue : 0.0
        var dimensions = CGSize(width: 1280.0, height: 720.0)
        if let track = asset.tracks(withMediaType: .video).first {
            let transformed = track.naturalSize.applying(track.preferredTransform)
            if transformed.width != 0.0 && transformed.height != 0.0 {
                dimensions = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            }
        }
        let resource = LocalFileMediaResource(fileId: randomId, size: fileSize)
        context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: targetURL.path)
        let resolvedMimeType = (mimeType?.hasPrefix("video/") == true ? mimeType : nil) ?? "video/mp4"
        let attributes: [TelegramMediaFileAttribute] = [
            .FileName(fileName: source.filename),
            .Video(duration: duration, size: PixelDimensions(dimensions), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)
        ]
        return TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: resolvedMimeType,
            size: fileSize,
            attributes: attributes,
            alternativeRepresentations: []
        )
    }
}

private func patchgramAudioTags(asset: AVURLAsset) -> (title: String?, artist: String?, artwork: Data?) {
    func string(_ key: AVMetadataKey) -> String? {
        let value = AVMetadataItem.metadataItems(from: asset.commonMetadata, withKey: key, keySpace: .common).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }
    let artwork = AVMetadataItem.metadataItems(from: asset.commonMetadata, withKey: AVMetadataKey.commonKeyArtwork, keySpace: .common).first?.dataValue
    return (string(.commonKeyTitle), string(.commonKeyArtist), artwork)
}

// oEmbed of the page a sound came from: its title, author and cover. Only sites that answer it
// without a key; nil for the rest.
private func patchgramAudioOEmbed(pageURL: URL) -> (title: String?, author: String?, thumbnailURL: URL?)? {
    guard let host = pageURL.host?.lowercased() else {
        return nil
    }
    let endpoint: String
    if patchgramHost(host, belongsTo: "soundcloud.com") {
        endpoint = "https://soundcloud.com/oembed"
    } else if patchgramHost(host, belongsTo: "youtube.com") || patchgramHost(host, belongsTo: "youtu.be") {
        endpoint = "https://www.youtube.com/oembed"
    } else {
        return nil
    }
    guard var components = URLComponents(string: endpoint) else {
        return nil
    }
    components.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "url", value: pageURL.absoluteString)]
    guard let url = components.url, let data = patchgramFetchSmallData(url), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        return nil
    }
    let author = (json["author_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    var title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    // SoundCloud titles its oEmbed "<track> by <author>".
    if let author, !author.isEmpty, let current = title, current.hasSuffix(" by " + author) {
        title = String(current.dropLast(author.count + 4))
    }
    let thumbnailURL = (json["thumbnail_url"] as? String).flatMap(patchgramValidatedHTTPSURL)
    return (title?.isEmpty == false ? title : nil, author?.isEmpty == false ? author : nil, thumbnailURL)
}

// A small HTTPS GET (oEmbed, a cover) on the download's own background queue: bounded, at most 4 MB.
private func patchgramFetchSmallData(_ url: URL) -> Data? {
    guard url.scheme?.lowercased() == "https" else {
        return nil
    }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 5.0
    configuration.timeoutIntervalForResource = 6.0
    let session = URLSession(configuration: configuration)
    defer {
        session.finishTasksAndInvalidate()
    }
    let semaphore = DispatchSemaphore(value: 0)
    var result: Data?
    session.dataTask(with: url, completionHandler: { data, response, _ in
        if let data, (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4 * 1024 * 1024 {
            result = data
        }
        semaphore.signal()
    }).resume()
    _ = semaphore.wait(timeout: .now() + 7.0)
    return result
}

// A music file's cover goes out as its thumbnail: a JPEG no larger than 320 px, as Telegram expects.
private func patchgramAudioCoverThumbnail(_ data: Data) -> (data: Data, dimensions: PixelDimensions)? {
    guard let image = UIImage(data: data), image.size.width >= 1.0, image.size.height >= 1.0 else {
        return nil
    }
    let size = image.size.fitted(CGSize(width: 320.0, height: 320.0))
    guard let scaled = generateScaledImage(image: image, size: CGSize(width: floor(size.width), height: floor(size.height)), opaque: true, scale: 1.0), let jpeg = scaled.jpegData(compressionQuality: 0.8) else {
        return nil
    }
    return (jpeg, PixelDimensions(width: Int32(floor(size.width)), height: Int32(floor(size.height))))
}

private func patchgramNormalizedJPEG(from url: URL) throws -> (Data, PixelDimensions) {
    let sourceData = try Data(contentsOf: url, options: [.mappedIfSafe])
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let imageSource = CGImageSourceCreateWithData(sourceData as CFData, nil), let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, options) else {
        throw PatchgramLinkDownloadError.unsupported
    }

    let image = UIImage(cgImage: cgImage, scale: 1.0, orientation: imageOrientationFromSource(imageSource))
    let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    guard pixelSize.width >= 1.0, pixelSize.height >= 1.0, pixelSize.width <= 16_384.0, pixelSize.height <= 16_384.0, pixelSize.width * pixelSize.height <= 100_000_000.0 else {
        throw PatchgramLinkDownloadError.unsupported
    }

    // Encoded exactly the way the app encodes a photo it produces itself (see
    // patchgramSendImageToChat): a flattened scale-1 bitmap, then compressImageToJPEG. Encoding a
    // UIGraphicsImageRenderer result with jpegData instead leaves an orientation tag on the file —
    // UIImage(data:) applies it and reports the rotated size, the bubble's own decode does not, and
    // the picture ends up laid out for one size and painted at another: drawn across part of the
    // bubble with placeholder grey over the rest. Only this device is wrong, since the file that
    // travels carries its own header.
    let scaledSize = pixelSize.aspectFittedOrSmaller(CGSize(width: 2560.0, height: 2560.0))
    let targetSize = CGSize(width: max(1.0, floor(scaledSize.width)), height: max(1.0, floor(scaledSize.height)))
    guard let scaledImage = generateScaledImage(image: image, size: targetSize, opaque: true, scale: 1.0) else {
        throw PatchgramLinkDownloadError.unsupported
    }
    let scratchFile = EngineTempBox.shared.tempFile(fileName: "file")
    let data = compressImageToJPEG(scaledImage, quality: 0.75, tempFilePath: scratchFile.path)
    EngineTempBox.shared.dispose(scratchFile)
    guard let data else {
        throw PatchgramLinkDownloadError.unsupported
    }

    // Declared from the bytes that will travel, not from the bitmap they came out of.
    let encodedSize = (UIImage(data: data)?.size).flatMap { size -> CGSize? in
        return size.width >= 1.0 && size.height >= 1.0 ? size : nil
    } ?? targetSize
    return (data, PixelDimensions(encodedSize))
}

private func patchgramAudioMimeType(responseMimeType: String?, filename: String) -> String {
    if let responseMimeType, responseMimeType.lowercased().hasPrefix("audio/") {
        return responseMimeType
    }
    switch (filename as NSString).pathExtension.lowercased() {
    case "m4a", "mp4":
        return "audio/mp4"
    case "ogg", "opus":
        return "audio/ogg"
    case "wav":
        return "audio/wav"
    default:
        return "audio/mpeg"
    }
}

private func patchgramEnqueueDownloadedMedia(_ mediaReferences: [AnyMediaReference], using template: EnqueueMessage, metadata: PatchgramTikTokMetadata?, showsSource: Bool, maxCaptionLength: Int) -> [EnqueueMessage]? {
    guard case let .message(text, attributes, inlineStickers, _, threadId, replyToMessageId, replyToStoryId, _, correlationId, bubbleUpEmojiOrStickersets) = template else {
        return nil
    }
    let caption = patchgramTikTokCaption(text: text, attributes: attributes, metadata: metadata, showsSource: showsSource, maxLength: maxCaptionLength)
    var updatedAttributes = attributes.filter {
        !($0 is TextEntitiesMessageAttribute) && !($0 is WebpagePreviewMessageAttribute) && !($0 is OutgoingContentInfoMessageAttribute)
    }
    var flags: OutgoingContentInfoFlags = [.disableLinkPreviews]
    for attribute in attributes {
        if let attribute = attribute as? OutgoingContentInfoMessageAttribute {
            flags.formUnion(attribute.flags)
        }
    }
    flags.remove(.patchgramForceLinkPreview)
    updatedAttributes.append(OutgoingContentInfoMessageAttribute(flags: flags))
    let groupableMediaCount = mediaReferences.reduce(into: 0) { count, mediaReference in
        if patchgramMediaSupportsGrouping(mediaReference.media) {
            count += 1
        }
    }
    var groupingKey: Int64? = groupableMediaCount > 1 ? Int64.random(in: Int64.min ... Int64.max) : nil
    var groupableIndex = 0
    var result: [EnqueueMessage] = []
    for (index, mediaReference) in mediaReferences.enumerated() {
        let media = mediaReference.media
        let localGroupingKey: Int64?
        if patchgramMediaSupportsGrouping(media) {
            if groupableIndex != 0 && groupableIndex % 10 == 0 {
                groupingKey = Int64.random(in: Int64.min ... Int64.max)
            }
            localGroupingKey = groupingKey
            groupableIndex += 1
        } else {
            localGroupingKey = nil
        }
        var messageAttributes = updatedAttributes
        if index == 0, let caption {
            messageAttributes.append(TextEntitiesMessageAttribute(entities: caption.entities))
        }
        result.append(.message(
            text: index == 0 ? (caption?.text ?? "") : "",
            attributes: messageAttributes,
            inlineStickers: index == 0 && caption != nil ? inlineStickers : [:],
            mediaReference: mediaReference,
            threadId: threadId,
            replyToMessageId: replyToMessageId,
            replyToStoryId: replyToStoryId,
            localGroupingKey: localGroupingKey,
            correlationId: index == 0 ? correlationId : nil,
            bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets
        ))
    }
    return result
}

// A photo post's slideshow is capped: past this many pictures the post goes out as albums instead,
// the way it did before rich messages could carry it.
private let patchgramTikTokRichMessageMaxVisualMedia = 20

// Patchgram "Rich message with buttons": a downloaded TikTok post sent as a rich message — the
// video, or a photo post's pictures as a slideshow to swipe through with its sound under it, then
// the user's own text, the description as a quote with its hashtags and @mentions linked to TikTok,
// and a row of buttons for the author's profile and the original post. The same switches as the
// caption decide what appears; the user's text goes in plain, without its formatting. Returns nil
// for anything else (no picture, more than one sound, an unknown media kind), which then goes out
// as ordinary messages.
private func patchgramDownloadRichMessage(medias: [EngineRawMedia], using template: EnqueueMessage, service: PatchgramLinkDownloadService, metadata: PatchgramTikTokMetadata?) -> EnqueueMessage? {
    let isTikTok = service == .tiktok
    guard case let .message(text, attributes, _, _, threadId, replyToMessageId, replyToStoryId, _, correlationId, bubbleUpEmojiOrStickersets) = template, let input = patchgramLeadingLinkInput(text) else {
        return nil
    }
    let emptyCaption = InstantPageCaption(text: .empty, credit: .empty)
    var visualBlocks: [InstantPageBlock] = []
    var audioBlocks: [InstantPageBlock] = []
    var pageMedia: [EngineMedia.Id: EngineMedia] = [:]
    for media in medias {
        if let image = media as? TelegramMediaImage {
            visualBlocks.append(.image(id: image.imageId, caption: emptyCaption, url: nil, webpageId: nil, spoiler: false))
            pageMedia[image.imageId] = .image(image)
        } else if let file = media as? TelegramMediaFile, file.isVideo {
            visualBlocks.append(.video(id: file.fileId, caption: emptyCaption, autoplay: false, loop: false, spoiler: false))
            pageMedia[file.fileId] = .file(file)
        } else if let file = media as? TelegramMediaFile, file.isMusic, !isTikTok {
            // Other sites name the file after the track ("Flickermood.m4a"), which already reads well.
            audioBlocks.append(.audio(id: file.fileId, caption: emptyCaption))
            pageMedia[file.fileId] = .file(file)
        } else if let file = media as? TelegramMediaFile, file.isMusic {
            // The downloaded name ("tiktok_<user>_<id>_audio_original") would be the row's title;
            // the row reads like TikTok's own sound label instead. It is message content, seen by
            // the recipients, so it is not localized.
            let audioFile = file.withUpdatedAttributes(file.attributes.map { attribute in
                if case let .Audio(isVoice, duration, _, _, waveform) = attribute {
                    return .Audio(isVoice: isVoice, duration: duration, title: "Original sound", performer: metadata?.authorUsername.map { "@" + $0 }, waveform: waveform)
                }
                return attribute
            })
            audioBlocks.append(.audio(id: audioFile.fileId, caption: emptyCaption))
            pageMedia[audioFile.fileId] = .file(audioFile)
        } else {
            return nil
        }
    }
    // A sound on its own (SoundCloud, or "Audio only") is a rich message too: the player and the buttons.
    guard !(visualBlocks.isEmpty && audioBlocks.isEmpty), visualBlocks.count <= patchgramTikTokRichMessageMaxVisualMedia, audioBlocks.count <= 1 else {
        return nil
    }
    let caption = String(text[input.captionRange])
    var blocks: [InstantPageBlock] = visualBlocks.count <= 1 ? visualBlocks : [.slideshow(items: visualBlocks, caption: emptyCaption)]
    blocks.append(contentsOf: audioBlocks)
    if !caption.isEmpty {
        blocks.append(.paragraph(.plain(caption)))
    }
    if isTikTok, PatchgramRuntime.tikTokDescription, let description = metadata?.description {
        blocks.append(.blockQuote(blocks: [.paragraph(patchgramTikTokRichDescription(description))], caption: .empty, collapsed: description.count > 200 ? true : nil))
    }
    var buttons: [InstantPageButton] = []
    if isTikTok, PatchgramRuntime.tikTokAuthor, let username = metadata?.authorUsername {
        buttons.append(InstantPageButton(text: .plain("@" + username), action: .url("https://www.tiktok.com/@" + username), color: nil))
    }
    if service.showsSourceLink {
        buttons.append(InstantPageButton(text: .plain("Source"), action: .url(input.url.absoluteString), color: nil))
    }
    if !buttons.isEmpty {
        blocks.append(.buttonRow(alignment: .justify, buttons: buttons))
    }
    let page = InstantPage(blocks: blocks, media: pageMedia, isComplete: true, rtl: false, url: "", views: nil)

    var newAttributes = attributes.filter {
        !($0 is TextEntitiesMessageAttribute) && !($0 is WebpagePreviewMessageAttribute) && !($0 is OutgoingContentInfoMessageAttribute)
    }
    var flags: OutgoingContentInfoFlags = [.disableLinkPreviews]
    for attribute in attributes {
        if let attribute = attribute as? OutgoingContentInfoMessageAttribute {
            flags.formUnion(attribute.flags)
        }
    }
    flags.remove(.patchgramForceLinkPreview)
    newAttributes.append(OutgoingContentInfoMessageAttribute(flags: flags))
    newAttributes.append(RichTextMessageAttribute(instantPage: page, fullInstantPage: nil))
    return .message(
        text: "",
        attributes: newAttributes,
        inlineStickers: [:],
        mediaReference: nil,
        threadId: threadId,
        replyToMessageId: replyToMessageId,
        replyToStoryId: replyToStoryId,
        localGroupingKey: nil,
        correlationId: correlationId,
        bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets
    )
}

// A TikTok description with its #hashtags and @mentions turned into links to TikTok's tag and profile
// pages; everything else stays plain.
private func patchgramTikTokRichDescription(_ description: String) -> RichText {
    guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_])([#@])([\\p{L}\\p{N}_.]+)", options: []) else {
        return .plain(description)
    }
    let nsDescription = description as NSString
    var parts: [RichText] = []
    var location = 0
    for match in regex.matches(in: description, options: [], range: NSRange(location: 0, length: nsDescription.length)) {
        if match.range.location > location {
            parts.append(.plain(nsDescription.substring(with: NSRange(location: location, length: match.range.location - location))))
        }
        let token = nsDescription.substring(with: match.range)
        var name = nsDescription.substring(with: match.range(at: 2))
        while name.hasSuffix(".") {
            name.removeLast()
        }
        let isHashtag = nsDescription.substring(with: match.range(at: 1)) == "#"
        let url: String?
        if isHashtag {
            url = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).map { "https://www.tiktok.com/tag/" + $0 }
        } else {
            url = patchgramSanitizedTikTokUsername(name).map { "https://www.tiktok.com/@" + $0 }
        }
        if let url, !name.isEmpty {
            let linkText = (isHashtag ? "#" : "@") + name
            parts.append(.url(text: .plain(linkText), url: url, webpageId: nil))
            if linkText.count < token.count {
                parts.append(.plain(String(token.dropFirst(linkText.count))))
            }
        } else {
            parts.append(.plain(token))
        }
        location = match.range.location + match.range.length
    }
    if location < nsDescription.length {
        parts.append(.plain(nsDescription.substring(from: location)))
    }
    return parts.count == 1 ? parts[0] : .concat(parts)
}

private func patchgramMediaSupportsGrouping(_ media: EngineRawMedia) -> Bool {
    if media is TelegramMediaImage {
        return true
    }
    return (media as? TelegramMediaFile)?.isVideo == true
}

private func patchgramCleanOldLinkDownloads() {
    guard let directory = try? patchgramLinkDownloadsDirectory(), let files = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
    ) else {
        return
    }
    let cutoff = Date().addingTimeInterval(-7.0 * 24.0 * 60.0 * 60.0)
    for file in files {
        let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let date {
            if date < cutoff {
                try? FileManager.default.removeItem(at: file)
            }
        } else {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
