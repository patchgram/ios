import Foundation

typealias CMSampleBuffer = Int
struct CMTime { static let zero = CMTime() }
func createSampleBuffer(fromSampleBuffer: Int, withTimeOffset: CMTime, duration: CMTime?, displayImmediately: Bool) -> Int? { fromSampleBuffer }

final class FFMpegFileReader {
    enum Source { case file(String) }
    enum MediaType { case video }
    enum Stream { case mediaType(MediaType) }
    struct Frame { let sampleBuffer: Int }
    enum Result { case frame(Frame), endOfStream, error, waitingForMoreData }
    static var opens = 0
    static var reads = 0
    static var skipLoopFilterRequests: [Bool] = []
    static var sequences: [[Result]] = []
    var remaining: [Result]
    init?(source: Source, useHardwareAcceleration: Bool, skipLoopFilter: Bool, selectedStream: Stream, seek: Int?, maxReadablePts: Int?) {
        Self.skipLoopFilterRequests.append(skipLoopFilter)
        let index = Self.opens
        Self.opens += 1
        guard !Self.sequences.isEmpty else { return nil }
        self.remaining = Self.sequences[min(index, Self.sequences.count - 1)]
    }
    func readFrame() -> Result {
        Self.reads += 1
        return remaining.isEmpty ? .endOfStream : remaining.removeFirst()
    }
}
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
