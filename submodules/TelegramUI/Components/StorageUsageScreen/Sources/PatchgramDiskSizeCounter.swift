import Foundation

// `VDIR` and `VLNK` of <sys/vnode.h>, which the iOS SDK does not have.
private let directoryObjectType: fsobj_type_t = 2
private let symbolicLinkObjectType: fsobj_type_t = 5

/// Sums the allocated size of the files under a directory. `getattrlistbulk` returns the name, type, size and
/// link count of many entries in one call: asking for each file on its own took 15 times longer on the
/// animation cache's tens of thousands of small files.
///
/// Not thread-safe: use one instance on one thread.
final class PatchgramDiskSizeCounter {
    private static let bufferSize = 256 * 1024

    // A file reachable by several hard links (MediaBox links a finished `_partial`, a chat export links
    // media-box files) is counted once, at the first path met.
    private var seenFileIds = Set<UInt64>()
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: PatchgramDiskSizeCounter.bufferSize, alignment: 16)
    private let isCancelled: () -> Bool

    /// `isCancelled` is read before every directory; once it returns true, the sizes are incomplete.
    init(isCancelled: @escaping () -> Bool = { false }) {
        self.isCancelled = isCancelled
    }

    deinit {
        self.buffer.deallocate()
    }

    /// `excludedPaths` are standardized paths.
    func size(ofPath path: String, excluding excludedPaths: Set<String> = Set()) -> Int64 {
        return self.size(ofDirectory: URL(fileURLWithPath: path).standardizedFileURL.path, excluding: excludedPaths)
    }

    private func size(ofDirectory path: String, excluding excludedPaths: Set<String>) -> Int64 {
        if self.isCancelled() {
            return 0
        }
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if descriptor < 0 {
            return 0
        }

        let nameAttribute = attrgroup_t(ATTR_CMN_NAME)
        let typeAttribute = attrgroup_t(ATTR_CMN_OBJTYPE)
        let fileIdAttribute = attrgroup_t(ATTR_CMN_FILEID)
        let errorAttribute = attrgroup_t(ATTR_CMN_ERROR)
        let linkCountAttribute = attrgroup_t(ATTR_FILE_LINKCOUNT)
        let allocatedSizeAttribute = attrgroup_t(ATTR_FILE_ALLOCSIZE)

        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | errorAttribute | nameAttribute | typeAttribute | fileIdAttribute
        attributes.fileattr = linkCountAttribute | allocatedSizeAttribute

        var total: Int64 = 0
        var subdirectories: [String] = []
        while true {
            let count = getattrlistbulk(descriptor, &attributes, self.buffer, PatchgramDiskSizeCounter.bufferSize, 0)
            if count <= 0 {
                break
            }
            var entry = UnsafeRawPointer(self.buffer)
            for _ in 0 ..< count {
                let entryLength = Int(entry.loadUnaligned(as: UInt32.self))
                defer {
                    entry += entryLength
                }

                // The values follow in this fixed order, each present only when `returned` has its bit.
                var field = entry + MemoryLayout<UInt32>.size
                let returned = field.loadUnaligned(as: attribute_set_t.self)
                field += MemoryLayout<attribute_set_t>.size
                if returned.commonattr & errorAttribute != 0 {
                    continue
                }
                guard returned.commonattr & nameAttribute != 0, returned.commonattr & typeAttribute != 0 else {
                    continue
                }
                let nameReference = field.loadUnaligned(as: attrreference_t.self)
                let name = field + Int(nameReference.attr_dataoffset)
                field += MemoryLayout<attrreference_t>.size
                let type = field.loadUnaligned(as: fsobj_type_t.self)
                field += MemoryLayout<fsobj_type_t>.size
                var fileId: UInt64?
                if returned.commonattr & fileIdAttribute != 0 {
                    fileId = field.loadUnaligned(as: UInt64.self)
                    field += MemoryLayout<UInt64>.size
                }

                let isDirectory = type == directoryObjectType
                if type == symbolicLinkObjectType {
                    continue
                }
                if isDirectory || !excludedPaths.isEmpty {
                    let entryPath = path + "/" + String(cString: name.assumingMemoryBound(to: CChar.self))
                    if excludedPaths.contains(entryPath) {
                        continue
                    }
                    if isDirectory {
                        subdirectories.append(entryPath)
                        continue
                    }
                }

                var linkCount: UInt32 = 1
                if returned.fileattr & linkCountAttribute != 0 {
                    linkCount = field.loadUnaligned(as: UInt32.self)
                    field += MemoryLayout<UInt32>.size
                }
                guard returned.fileattr & allocatedSizeAttribute != 0 else {
                    continue
                }
                if linkCount > 1, let fileId, !self.seenFileIds.insert(fileId).inserted {
                    continue
                }
                total += field.loadUnaligned(as: Int64.self)
            }
        }
        // Closed before descending, so that a deep tree holds one descriptor at a time.
        close(descriptor)

        for subdirectory in subdirectories {
            total += self.size(ofDirectory: subdirectory, excluding: excludedPaths)
        }
        return total
    }
}
