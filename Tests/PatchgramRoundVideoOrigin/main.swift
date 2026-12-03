import AVFoundation
import CoreVideo
import Foundation

// Compiled together with submodules/TelegramCore/Sources/PatchgramRoundVideoOrigin.swift and
// PatchgramRoundVideoSpoof.swift by run.py.

// The one runtime value the spoofer reads (`PatchgramRoundVideoSpoof.current`).
enum PatchgramRuntime {
    static var roundVideoOriginTargetId = ""
}

var failures = 0
func check(_ condition: Bool, _ message: String) {
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

// MARK: - Box builders (big-endian ISO BMFF)

func be32(_ value: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (24 - $0 * 8)) } }
func be64(_ value: UInt64) -> [UInt8] { (0 ..< 8).map { UInt8(truncatingIfNeeded: value >> (56 - $0 * 8)) } }
func type(_ string: String) -> [UInt8] { Array(string.data(using: .isoLatin1)!) }
func box(_ name: String, _ body: [UInt8]) -> [UInt8] { be32(UInt32(8 + body.count)) + type(name) + body }
func largeBox(_ name: String, _ body: [UInt8]) -> [UInt8] { be32(1) + type(name) + be64(UInt64(16 + body.count)) + body }
func fullBox(_ name: String, _ body: [UInt8]) -> [UInt8] { box(name, [0, 0, 0, 0] + body) }
func ftyp(_ major: String, _ minor: UInt32, _ brands: [String]) -> [UInt8] { box("ftyp", type(major) + be32(minor) + brands.flatMap(type)) }
func hdlr(_ handler: String, _ name: String) -> [UInt8] {
    fullBox("hdlr", be32(0) + type(handler) + [UInt8](repeating: 0, count: 12) + Array(name.utf8) + [0])
}
func track(_ handler: String, _ name: String) -> [UInt8] { box("trak", box("mdia", hdlr(handler, name))) }
func mdat(_ payload: [UInt8]) -> [UInt8] { box("mdat", payload) }

// Android, as MP4Builder.java writes it: ftyp first, mdat, moov last, no udta.
let androidFtyp = ftyp("isom", 512, ["isom", "iso2", "avc1", "mp41"])
let androidMoov = box("moov", track("vide", "VideoHandle") + track("soun", "SoundHandle"))
let android = androidFtyp + mdat([UInt8](repeating: 0x11, count: 256)) + androidMoov

// Telegram Desktop, as FFmpeg's mp4 muxer writes it (movenc.c): same ftyp, FFmpeg handler names and
// moov/udta/meta(full box)/hdlr(mdir)+ilst/©too/data("Lavf…").
let lavf = "Lavf61.7.100"
let ffmpegMeta = fullBox("meta", hdlr("mdir", "") + box("ilst", box("\u{A9}too", box("data", be32(1) + be32(0) + Array(lavf.utf8)))))
let desktopMoov = box("moov", track("vide", "VideoHandler") + track("soun", "SoundHandler") + box("udta", ffmpegMeta))
let desktop = androidFtyp + mdat([UInt8](repeating: 0x22, count: 256)) + desktopMoov

func origin(_ bytes: [UInt8]) -> PatchgramRoundVideoOrigin? {
    PatchgramRoundVideoOrigin.readFingerprint(data: Data(bytes)).map(PatchgramRoundVideoOrigin.classify)
}

check(origin(android) == .android, "Android MP4Builder layout")
check(origin(desktop) == .desktop(tool: lavf), "Desktop FFmpeg layout")
// Faststart order (moov before mdat) and a 64-bit mdat size.
check(origin(androidFtyp + desktopMoov + mdat([1, 2, 3])) == .desktop(tool: lavf), "moov before mdat")
check(origin(androidFtyp + largeBox("mdat", [UInt8](repeating: 0, count: 64)) + androidMoov) == .android, "64-bit mdat size")
// QuickTime-style user data (udta/©too with length + language) and a QuickTime meta.
let quickTimeTool = box("\u{A9}too", [0, UInt8(lavf.utf8.count), 0x55, 0xC4] + Array(lavf.utf8))
check(origin(androidFtyp + box("moov", track("vide", "VideoHandler") + box("udta", quickTimeTool))) == .desktop(tool: lavf), "QuickTime udta ©too")
// Bytes that a substring search would take for Apple or FFmpeg sit inside media data only.
let decoy = Array("Core Media Video Apple com.apple Lavf60".utf8)
check(origin(androidFtyp + mdat(decoy) + androidMoov) == .android, "decoy bytes in mdat are ignored")
// Recognised structure, unknown writer.
check(origin(androidFtyp + box("moov", track("vide", "ISO Media file produced by Google Inc."))) == .unrecognized, "unknown handler name")
check(origin(ftyp("isom", 512, ["isom"]) + box("moov", track("vide", "VideoHandle") + box("udta", ffmpegMeta))) == .desktop(tool: lavf), "an encoder tag outranks handler names")

// Not an answer: truncated, no moov, not an MP4.
check(origin(Array(android.dropLast(4))) == nil, "truncated moov")
check(origin(androidFtyp + mdat([0])) == nil, "no moov")
check(origin(Array("OggS".utf8) + [UInt8](repeating: 0, count: 60)) == nil, "not an MP4")
check(origin(androidMoov + androidFtyp) == nil, "moov before ftyp")
check(origin([]) == nil, "empty")
// A box claiming more bytes than the file has.
check(origin(androidFtyp + be32(0x7FFF_FFFF) + type("mdat") + [0, 0]) == nil, "overrunning box")

// MARK: - iOS / macOS: measured from AVAssetWriter itself, not a hand-built file.

func writeWithAVAssetWriter(to url: URL, optimizeForNetworkUse: Bool) -> Bool {
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(url: url, fileType: .mp4) else { return false }
    writer.shouldOptimizeForNetworkUse = optimizeForNetworkUse
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 384, AVVideoHeightKey: 384])
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 384, kCVPixelBufferHeightKey as String: 384])
    writer.add(video)
    writer.add(audio)
    guard writer.startWriting() else { return false }
    writer.startSession(atSourceTime: .zero)
    for frame in 0 ..< 15 {
        while !video.isReadyForMoreMediaData { usleep(1000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    var format: CMAudioFormatDescription?
    var description = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    for packet in 0 ..< 24 {
        while !audio.isReadyForMoreMediaData { usleep(1000) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 2048, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 2048, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: 2048)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: 1024, presentationTimeStamp: CMTime(value: CMTimeValue(packet * 1024), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample)
        audio.append(sample!)
    }
    video.markAsFinished()
    audio.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    return writer.status == .completed
}

let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("round-origin-\(getpid())")
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
for optimize in [true, false] {
    let url = directory.appendingPathComponent("apple-\(optimize).mp4")
    guard writeWithAVAssetWriter(to: url, optimizeForNetworkUse: optimize) else {
        check(false, "AVAssetWriter could not write a sample (optimizeForNetworkUse: \(optimize))")
        continue
    }
    let fingerprint = PatchgramRoundVideoOrigin.readFingerprint(path: url.path)
    check(fingerprint?.majorBrand == "mp42", "AVAssetWriter major brand, got \(String(describing: fingerprint?.majorBrand))")
    check(fingerprint?.handlerNames["vide"] == "Core Media Video", "AVAssetWriter video handler, got \(String(describing: fingerprint?.handlerNames))")
    check(fingerprint?.encodingTool == nil, "AVAssetWriter writes no encoder tag")
    check(fingerprint.map(PatchgramRoundVideoOrigin.classify) == .apple, "AVAssetWriter file reads as iPhone / macOS (optimizeForNetworkUse: \(optimize))")

    // Spoofing rewrites the same file into each target's fields and leaves it playable.
    guard let original = try? Data(contentsOf: url) else {
        check(false, "read AVAssetWriter sample")
        continue
    }
    let moovLast = !optimize
    let expectations: [(PatchgramRoundVideoSpoof, PatchgramRoundVideoOrigin)] = [
        (.android, .android),
        (.desktop, moovLast ? .desktop(tool: "Lavf61.7.100") : .unrecognized),
        (.iphone, .apple),
    ]
    func videoSampleCount(_ url: URL) -> Int? {
        let asset = AVURLAsset(url: url)
        guard let reader = try? AVAssetReader(asset: asset), let videoTrack = asset.tracks(withMediaType: .video).first else {
            return nil
        }
        let output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var samples = 0
        while output.copyNextSampleBuffer() != nil {
            samples += 1
        }
        return samples
    }
    let originalSamples = videoSampleCount(url)
    for (target, expected) in expectations {
        var data = original
        check(target.patchContainer(&data), "patch to \(target) (optimizeForNetworkUse: \(optimize))")
        let result = PatchgramRoundVideoOrigin.readFingerprint(data: data).map(PatchgramRoundVideoOrigin.classify)
        check(result == expected, "spoofed to \(target) reads \(String(describing: result)), expected \(expected) (optimizeForNetworkUse: \(optimize))")
        if target != .desktop || !moovLast {
            check(data.count == original.count, "spoof to \(target) keeps the file size")
        }
        let patched = directory.appendingPathComponent("spoof-\(target)-\(optimize).mp4")
        try? data.write(to: patched)
        let asset = AVURLAsset(url: patched)
        let tracks = asset.tracks
        check(tracks.count == 2 && asset.duration.seconds > 0.4, "spoofed to \(target) still opens with both tracks (optimizeForNetworkUse: \(optimize))")
        let samples = videoSampleCount(patched)
        check(samples != nil && samples == originalSamples, "spoofed to \(target) reads every video sample, got \(String(describing: samples)) of \(String(describing: originalSamples))")
    }
}

// The file name half (the exteraGram heuristic) and the attribute each target sends.
check(PatchgramRoundVideoOrigin.classify(fileName: "video.mp4") == .apple, "video.mp4 is iOS")
check(PatchgramRoundVideoOrigin.classify(fileName: "round_2026-11-10_03-15-22.mp4") == .desktop(tool: ""), "round_*.mp4 is Desktop")
check(PatchgramRoundVideoOrigin.classify(fileName: nil) == .android, "no name is Android")
check(PatchgramRoundVideoOrigin.classify(fileName: "clip.mov") == nil, "another name says nothing")
check(PatchgramRoundVideoSpoof.android.fileName() == nil, "Android spoof sends no name")
check(PatchgramRoundVideoSpoof.desktop.fileName().map { PatchgramRoundVideoOrigin.classify(fileName: $0) } == .desktop(tool: ""), "Desktop spoof name reads as Desktop")
check(PatchgramRoundVideoSpoof.iphone.fileName() == "video.mp4", "iPhone spoof name")
var notMP4 = Data("OggS".utf8) + Data(count: 60)
check(!PatchgramRoundVideoSpoof.android.patchContainer(&notMP4), "a non-MP4 is not patched")

if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
print("PASS: Apple (AVAssetWriter, both moov placements), Android (MP4Builder), Desktop (FFmpeg), rejection cases, spoofing and file names")
