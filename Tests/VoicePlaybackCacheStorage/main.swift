import Darwin
import Foundation

var failures = 0
var checks = 0
func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        print("FAIL: \(message)")
        failures += 1
    }
}

let key = "1.100.0.42"
let duration = 100.0
func read(_ paths: [String], key: String = key, duration: Double = duration) -> VoicePlaybackCacheSnapshot {
    return VoicePlaybackCacheStorage.read(paths: paths, key: key, duration: duration)
}
@discardableResult
func write(_ paths: [String], _ timestamp: Double?, key: String = key, duration: Double = duration, identity: VoicePlaybackCacheIdentity? = nil) -> VoicePlaybackCacheIdentity? {
    return VoicePlaybackCacheStorage.write(paths: paths, key: key, timestamp: timestamp, duration: duration, expectedIdentity: identity)
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--fresh-reader" {
    let snapshot = read([CommandLine.arguments[2]])
    exit(snapshot.timestamp == 17.125 && snapshot.identity != nil ? 0 : 1)
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let originalBytes = Data("real cached media bytes".utf8)
func makeFile(_ name: String) throws -> String {
    let path = directory.appendingPathComponent(name).path
    try originalBytes.write(to: URL(fileURLWithPath: path))
    return path
}
func setRawAttribute(_ path: String, _ value: Data) {
    let result = value.withUnsafeBytes { bytes in
        setxattr(path, "cc.patchgram.playback." + key, bytes.baseAddress, bytes.count, 0, 0)
    }
    check(result == 0, "fixture xattr is written")
}

let a = try makeFile("a")
let b = try makeFile("b")
let initial = read([a])
check(initial.identity != nil && initial.timestamp == nil, "unmarked cached file has an identity")
let identity = write([a], 17.125)
check(identity != nil, "writing returns the cached file identity")
check(read([a]).timestamp == 17.125, "precise pause position is read back")
check(read([a]).identity == initial.identity, "setting an xattr does not change file identity")
let child = Process()
child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
child.arguments = ["--fresh-reader", a]
try child.run()
child.waitUntilExit()
check(child.terminationStatus == 0, "a fresh process restores the position")

write([a], 23, key: "2.100.0.42")
write([a], 31, key: "1.100.0.43")
write([a], 37, key: "1.101.0.42")
write([a], 41, key: "1.100.1.42")
check(read([a]).timestamp == 17.125, "other account, message, peer, and namespace keys remain independent")
check(read([a], key: "2.100.0.42").timestamp == 23, "account key has its own mark")
check(read([a], key: "1.100.0.43").timestamp == 31, "message key has its own mark")
check(read([a], key: "1.101.0.42").timestamp == 37, "peer key has its own mark")
check(read([a], key: "1.100.1.42").timestamp == 41, "namespace key has its own mark")
write([b], 52)
try FileManager.default.removeItem(atPath: a)
check(read([a]).identity == nil && read([a]).timestamp == nil, "deleting cached A removes A's mark")
check(read([b]).timestamp == 52, "deleting cached A preserves cached B's mark")
try originalBytes.write(to: URL(fileURLWithPath: a))
check(read([a]).timestamp == nil, "redownload at the same path has no previous position")
check(read([a]).identity != identity, "redownload has a different identity")
check(write([a], 66, identity: identity) == nil, "old session cannot write to redownloaded media")
check(read([a]).timestamp == nil, "rejected old session leaves redownload unmarked")

let partial = try makeFile("partial")
let complete = directory.appendingPathComponent("complete").path
let partialIdentity = write([complete, partial], 12)
check(partialIdentity != nil, "missing complete path falls back to existing partial")
let downloadingFile = try FileHandle(forWritingTo: URL(fileURLWithPath: partial))
try downloadingFile.seekToEnd()
try downloadingFile.write(contentsOf: Data("additional download bytes".utf8))
try downloadingFile.close()
check(read([partial]).identity == partialIdentity, "download growth does not change file identity")
check(read([partial]).timestamp == 12, "download growth preserves the saved position")
check(link(partial, complete) == 0, "fixture creates the actual cache promotion hardlink")
try FileManager.default.removeItem(atPath: partial)
check(read([complete, partial]).timestamp == 12, "partial to complete hardlink preserves the mark")
check(read([complete]).identity == partialIdentity, "hardlink promotion retains identity")
check(write([complete, partial], 18.75, identity: partialIdentity) != nil, "active player can write after hardlink promotion")
check(read([complete]).timestamp == 18.75, "promoted cache saves precise position")

let stalePartial = try makeFile("stale-partial")
let staleIdentity = write([stalePartial], 29)
check(write([complete, stalePartial], 99, identity: staleIdentity) == nil, "complete identity mismatch does not fall back to stale partial")
check(read([stalePartial]).timestamp == 29, "rejected fallback leaves stale partial untouched")
write([complete], nil)
check(read([complete, stalePartial]).timestamp == nil, "unmarked complete cache takes precedence over marked stale partial")

for value: Double? in [nil, 0, 100, 101] {
    write([b], 52)
    check(write([b], value) != nil, "clear operation succeeds")
    check(read([b]).timestamp == nil, "nil, zero, or completed playback clears the mark")
}
check(write([b], nil) != nil, "clearing an absent xattr succeeds")
write([b], 52)
for value in [Double.nan, Double.infinity, -Double.infinity, -1] {
    check(write([b], value) == nil, "invalid sample is rejected")
    check(read([b]).timestamp == 52, "invalid sample preserves a valid saved position")
}
for value in [Double.nan, Double.infinity, -1, 0] {
    check(write([b], 10, duration: value) == nil, "invalid duration rejects writes")
    check(read([b], duration: value).timestamp == nil, "invalid duration prevents restore")
    check(read([b]).timestamp == 52, "invalid duration preserves a valid saved position")
}
for value in ["broken", "nan", "inf", "-1", "0", "100", "101", String(repeating: "1", count: 4096)] {
    setRawAttribute(b, Data(value.utf8))
    check(read([b]).timestamp == nil, "corrupt, nonfinite, oversized, and out-of-range attributes do not restore")
    check(read([b]).identity != nil, "invalid mark still returns the file's identity")
}
setRawAttribute(b, Data([0xff, 0xfe]))
check(read([b]).timestamp == nil, "non-UTF8 attribute does not restore")

let symlinkPath = directory.appendingPathComponent("symlink").path
check(symlink(b, symlinkPath) == 0, "fixture creates a real symlink")
write([b], 52)
check(read([symlinkPath]).identity == nil, "read refuses symbolic links")
check(write([symlinkPath], 10) == nil, "write refuses symbolic links")
check(read([b]).timestamp == 52, "symlink refusal preserves the target mark")
for invalidKey in ["", key + "\0suffix", String(repeating: "x", count: 256)] {
    check(write([b], 10, key: invalidKey) == nil, "invalid attribute keys are rejected")
    check(read([b], key: invalidKey).timestamp == nil, "invalid attribute keys cannot alias a saved mark")
    check(read([b]).timestamp == 52, "invalid attribute keys preserve valid marks")
}
let missing = directory.appendingPathComponent("missing").path
check(write([missing], 10) == nil, "missing cache rejects writes")
check(!FileManager.default.fileExists(atPath: missing), "saving position never creates a media file")
let empty = directory.appendingPathComponent("empty").path
try Data().write(to: URL(fileURLWithPath: empty))
check(read([empty]).identity == nil && write([empty], 10) == nil, "empty cache files are ineligible")
check(read([directory.path]).identity == nil && write([directory.path], 10) == nil, "directories are ineligible")
let fifo = directory.appendingPathComponent("fifo").path
check(mkfifo(fifo, 0o600) == 0, "fixture creates a real FIFO")
check(read([fifo]).identity == nil && write([fifo], 10) == nil, "nonregular files are refused without blocking")
check(try Data(contentsOf: URL(fileURLWithPath: b)) == originalBytes, "xattr operations never rewrite media bytes")
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
