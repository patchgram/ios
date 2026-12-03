import Foundation

/// A small on-device journal of the share sheet's grid, kept in every build (release included) to catch cells that
/// vanish or avatars that blink, which happens only now and then. It records which cells are created and dropped, at
/// which visible bounds, when the list changes, and when a cell's avatar is asked to load a different image.
///
/// Nothing is written unless the sheet is open. Lines are batched in memory and appended to
/// `Documents/share-diagnostics.log` every two seconds on a utility queue; once the file would pass 1 MB it is deleted
/// and started over. Chats are identified by peer id only. The file never leaves the device on its own; it is read
/// back from the app's data container over the cable.
final class ShareScreenDiagnostics {
    static let shared = ShareScreenDiagnostics()

    private let queue = DispatchQueue(label: "ShareScreenDiagnostics", qos: .utility)
    private var pendingLines: [String] = []
    private var isFlushScheduled = false
    private let maximumFileSize: UInt64 = 1_000_000
    private let flushDelay: Double = 2.0
    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private init() {
    }

    func log(_ text: String) {
        let date = Date()
        self.queue.async {
            self.pendingLines.append("\(self.dateFormatter.string(from: date)) \(text)\n")
            if !self.isFlushScheduled {
                self.isFlushScheduled = true
                self.queue.asyncAfter(deadline: .now() + self.flushDelay) {
                    self.flushOnQueue()
                }
            }
        }
    }

    /// Writes what is pending now (the sheet closing), rather than at the next scheduled flush.
    func flush() {
        self.queue.async {
            self.flushOnQueue()
        }
    }

    private func flushOnQueue() {
        self.isFlushScheduled = false
        if self.pendingLines.isEmpty {
            return
        }
        let data = self.pendingLines.joined().data(using: .utf8) ?? Data()
        self.pendingLines.removeAll()
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let url = directory.appendingPathComponent("share-diagnostics.log")
        let fileManager = FileManager.default
        if let attributes = try? fileManager.attributesOfItem(atPath: url.path), let size = attributes[.size] as? UInt64, size + UInt64(data.count) > self.maximumFileSize {
            let _ = try? fileManager.removeItem(at: url)
        }
        if !fileManager.fileExists(atPath: url.path) {
            let _ = fileManager.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = FileHandle(forWritingAtPath: url.path) else {
            return
        }
        handle.seekToEndOfFile()
        handle.write(data)
        handle.closeFile()
    }
}
