import Foundation

// A recording in progress, persisted at start so it can be finished even if the process never gets
// to run the mix: the app can be jetsammed mid-call, or suspended right after the call ends while
// the (long) mix is still running. Everything needed to save the final file lives here — format and
// capture mode are snapshotted at start rather than read at stop, so a salvage produces exactly
// what a normal stop would have.
public struct PatchgramPendingCallRecording: Codable {
    public let id: String
    public let peerId: Int64
    public let peerName: String
    public let peerUsername: String?
    public let isGroupCall: Bool
    public let date: Int32
    public let format: Int32
    public let voiceCapture: Int32
    public var participants: [PatchgramCallParticipant]?

    public init(id: String, peerId: Int64, peerName: String, peerUsername: String?, isGroupCall: Bool, date: Int32, format: Int32, voiceCapture: Int32, participants: [PatchgramCallParticipant]?) {
        self.id = id
        self.peerId = peerId
        self.peerName = peerName
        self.peerUsername = peerUsername
        self.isGroupCall = isGroupCall
        self.date = date
        self.format = format
        self.voiceCapture = voiceCapture
        self.participants = participants
    }
}

// Finishes recordings the process didn't get to finish: mixes leftover capture pairs from the
// scratch directory into the store. Runs on launch and when the recordings screen opens.
public enum PatchgramCallRecordingSalvage {
    // Ids of recordings currently being captured or mixed by a live controller, so a salvage pass
    // never races an active session. Guarded by a lock: registration happens on the main thread,
    // the salvage pass runs on a utility queue.
    private static let activeLock = NSLock()
    private static var activeIds = Set<String>()
    private static var isRunning = false

    public static func setActive(_ active: Bool, id: String) {
        self.activeLock.lock()
        if active {
            self.activeIds.insert(id)
        } else {
            self.activeIds.remove(id)
        }
        self.activeLock.unlock()
    }

    /// Mixes and stores every leftover pending session. Safe to call from any thread; the work runs
    /// on a utility queue and `completion` (if any) fires on the main thread when the pass is done.
    public static func run(completion: (() -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async {
            self.activeLock.lock()
            let alreadyRunning = self.isRunning
            if !alreadyRunning {
                self.isRunning = true
            }
            self.activeLock.unlock()
            if alreadyRunning {
                if let completion {
                    DispatchQueue.main.async(execute: completion)
                }
                return
            }

            let scratch = PatchgramCallRecordingStore.scratchDirectory()
            for pending in PatchgramCallRecordingStore.pendingRecordings() {
                self.activeLock.lock()
                let isActive = self.activeIds.contains(pending.id)
                self.activeLock.unlock()
                if isActive {
                    continue
                }
                self.finish(pending: pending, scratch: scratch)
            }

            self.activeLock.lock()
            self.isRunning = false
            self.activeLock.unlock()
            if let completion {
                DispatchQueue.main.async(execute: completion)
            }
        }
    }

    private static func finish(pending: PatchgramPendingCallRecording, scratch: URL) {
        let micURL = scratch.appendingPathComponent(pending.id + "-mic.wav")
        let playoutURL = scratch.appendingPathComponent(pending.id + "-playout.wav")
        // A process killed mid-call leaves WAVs whose headers still say zero data; the samples are
        // there, only the sizes were never finalized. Repair before mixing or they read as empty.
        self.repairWavHeaderIfNeeded(url: micURL)
        self.repairWavHeaderIfNeeded(url: playoutURL)

        let format = PatchgramCallRecordingFormat(rawValue: pending.format) ?? .m4a
        let capture = PatchgramCallRecordingVoiceCapture(rawValue: pending.voiceCapture) ?? .everyone
        let fileName = pending.id + "." + format.fileExtension
        let outputURL = scratch.appendingPathComponent(fileName)
        if let duration = PatchgramCallRecordingMixer.mix(micURL: micURL, playoutURL: playoutURL, outputURL: outputURL, format: format, capture: capture), duration > 0.1,
           PatchgramCallRecordingStore.storeRecording(from: outputURL, fileName: fileName) {
            PatchgramCallRecordingStore.save(PatchgramCallRecordingInfo(
                id: pending.id,
                peerId: pending.peerId,
                peerName: pending.peerName,
                date: pending.date,
                duration: duration,
                fileName: fileName,
                format: format.fileExtension,
                voiceCapture: capture.rawValue,
                peerUsername: pending.peerUsername,
                isGroupCall: pending.isGroupCall,
                participants: pending.participants
            ))
        }
        // Either stored, or genuinely unmixable (e.g. the captures never got any audio) — a second
        // pass would fail the same way, so the scratch files go regardless.
        try? FileManager.default.removeItem(at: outputURL)
        PatchgramCallRecordingStore.removePendingRecording(id: pending.id)
    }

    // Rewrites the RIFF and data-chunk sizes from the actual file length when the header claims
    // less than the file holds. Scans the chunk list properly rather than assuming the canonical
    // 44-byte layout, but only ever grows sizes — a well-formed file is left untouched.
    private static func repairWavHeaderIfNeeded(url: URL) {
        guard let handle = try? FileHandle(forUpdating: url) else {
            return
        }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize > 44 else {
            return
        }
        func read(at offset: UInt64, count: Int) -> Data? {
            guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count), data.count == count else {
                return nil
            }
            return data
        }
        guard let riff = read(at: 0, count: 12), riff.prefix(4) == Data("RIFF".utf8), riff.suffix(4) == Data("WAVE".utf8) else {
            return
        }
        // Walk chunks to the "data" chunk.
        var offset: UInt64 = 12
        while offset + 8 <= fileSize {
            guard let header = read(at: offset, count: 8) else {
                return
            }
            let fourCC = header.prefix(4)
            let declaredSize = header.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
            if fourCC == Data("data".utf8) {
                let actualDataSize = fileSize - offset - 8
                if UInt64(declaredSize) < actualDataSize {
                    var dataSize = UInt32(clamping: actualDataSize).littleEndian
                    try? handle.seek(toOffset: offset + 4)
                    withUnsafeBytes(of: &dataSize) { try? handle.write(contentsOf: Data($0)) }
                    var riffSize = UInt32(clamping: fileSize - 8).littleEndian
                    try? handle.seek(toOffset: 4)
                    withUnsafeBytes(of: &riffSize) { try? handle.write(contentsOf: Data($0)) }
                }
                return
            }
            offset += 8 + UInt64(declaredSize) + UInt64(declaredSize % 2)
        }
    }
}
