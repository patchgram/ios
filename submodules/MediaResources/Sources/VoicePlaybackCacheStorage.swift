import Darwin
import Foundation

/// Identifies a cached file across hardlink promotion, but not deletion and redownload.
public struct VoicePlaybackCacheIdentity: Equatable {
    fileprivate let device: dev_t
    fileprivate let inode: ino_t
    fileprivate let birthSeconds: Int
    fileprivate let birthNanoseconds: Int
}

/// A valid cached file can have an identity without having a saved playback position.
public struct VoicePlaybackCacheSnapshot {
    public let timestamp: Double?
    public let identity: VoicePlaybackCacheIdentity?

    public init(timestamp: Double?, identity: VoicePlaybackCacheIdentity?) {
        self.timestamp = timestamp
        self.identity = identity
    }
}

/// Stores marks on existing media files so cache eviction also removes playback state.
/// Callers serialize access; this type does not choose a dispatch queue.
public enum VoicePlaybackCacheStorage {
    /// Reads the first eligible path, ordered complete before partial by the caller.
    public static func read(paths: [String], key: String, duration: Double) -> VoicePlaybackCacheSnapshot {
        guard let (descriptor, identity) = openFile(paths: paths) else {
            return VoicePlaybackCacheSnapshot(timestamp: nil, identity: nil)
        }
        defer { close(descriptor) }

        var timestamp: Double?
        if duration.isFinite, duration > 0, let name = attributeName(key: key) {
            // A Double's textual representation fits well within this fixed bound.
            // Read directly into it: never allocate a size supplied by a corrupt xattr.
            var bytes = [UInt8](repeating: 0, count: 64)
            let count = bytes.withUnsafeMutableBytes { buffer in
                fgetxattr(descriptor, name, buffer.baseAddress, buffer.count, 0, 0)
            }
            if count > 0, count <= bytes.count,
               let string = String(bytes: bytes.prefix(count), encoding: .utf8),
               let value = Double(string), value.isFinite, value > 0, value < duration {
                timestamp = value
            }
        }
        return VoicePlaybackCacheSnapshot(timestamp: timestamp, identity: identity)
    }

    /// Saves a finite position, or clears the mark for nil, zero, or completed playback.
    /// An identity mismatch fails without touching the replacement file or other paths.
    /// Callers retain their previous identity on failure to prevent stale-session writes.
    @discardableResult
    public static func write(paths: [String], key: String, timestamp: Double?, duration: Double, expectedIdentity: VoicePlaybackCacheIdentity?) -> VoicePlaybackCacheIdentity? {
        guard duration.isFinite, duration > 0, let name = attributeName(key: key) else {
            return nil
        }
        if let timestamp, !timestamp.isFinite || timestamp < 0 {
            return nil
        }
        guard let (descriptor, identity) = openFile(paths: paths) else {
            return nil
        }
        defer { close(descriptor) }
        if let expectedIdentity, expectedIdentity != identity {
            return nil
        }

        if let timestamp, timestamp > 0, timestamp < duration {
            let value = Data(String(timestamp).utf8)
            let result = value.withUnsafeBytes { buffer in
                fsetxattr(descriptor, name, buffer.baseAddress, buffer.count, 0, 0)
            }
            return result == 0 ? identity : nil
        } else {
            let result = fremovexattr(descriptor, name, 0)
            return result == 0 || errno == ENOATTR ? identity : nil
        }
    }

    private static func attributeName(key: String) -> String? {
        let name = "cc.patchgram.playback." + key
        guard !key.isEmpty, !key.utf8.contains(0), name.utf8.count <= XATTR_MAXNAMELEN else {
            return nil
        }
        return name
    }

    private static func openFile(paths: [String]) -> (Int32, VoicePlaybackCacheIdentity)? {
        for path in paths {
            guard !path.utf8.contains(0) else {
                continue
            }
            // Nonblocking prevents an unexpected FIFO from hanging before fstat.
            let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else {
                continue
            }
            var info = stat()
            guard fstat(descriptor, &info) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0 else {
                close(descriptor)
                continue
            }
            // mtime changes while downloading; ctime changes when setting an xattr.
            let identity = VoicePlaybackCacheIdentity(
                device: info.st_dev,
                inode: info.st_ino,
                birthSeconds: info.st_birthtimespec.tv_sec,
                birthNanoseconds: info.st_birthtimespec.tv_nsec
            )
            return (descriptor, identity)
        }
        return nil
    }
}
