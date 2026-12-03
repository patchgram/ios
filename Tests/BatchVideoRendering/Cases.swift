let scenario = CommandLine.arguments[1]
switch scenario {
case "normal":
    FFMpegFileReader.sequences = [[.frame(.init(sampleBuffer: 1)), .frame(.init(sampleBuffer: 2)), .endOfStream]]
case "empty":
    FFMpegFileReader.sequences = [[.endOfStream]]
case "empty-after-loop":
    FFMpegFileReader.sequences = [[.frame(.init(sampleBuffer: 7)), .endOfStream], [.endOfStream]]
case "error":
    FFMpegFileReader.sequences = [[.error]]
case "waiting":
    FFMpegFileReader.sequences = [[.waitingForMoreData]]
case "open-failure":
    FFMpegFileReader.sequences = []
default: fatalError("unknown case")
}
private let reader = ReadingContext(dataPath: "test-fixture")
if scenario == "normal" {
    check((0..<20).map { _ in reader.advance() } == (0..<20).map { Optional($0 % 2 + 1) }, "valid clips preserve frame order through ten loops")
    check(!reader.isFailed, "normal EOF is not failure")
} else {
    if scenario == "empty-after-loop" { check(reader.advance() == 7, "valid first frame is delivered") }
    check(reader.advance() == nil, "invalid reader terminates without a frame")
    check(reader.isFailed, "failed reader is terminal")
    let opens = FFMpegFileReader.opens
    let reads = FFMpegFileReader.reads
    for _ in 0..<20 { check(reader.advance() == nil, "failure stays terminal") }
    check(FFMpegFileReader.opens == opens && FFMpegFileReader.reads == reads, "failed target must not repeatedly decode or reopen")
    check(opens <= 2, "EOF recovery is bounded")
}
check(!FFMpegFileReader.skipLoopFilterRequests.isEmpty && FFMpegFileReader.skipLoopFilterRequests.allSatisfy { $0 }, "batch GIF decoders disable loop filtering on every open")
print("PASS: \(scenario)")
