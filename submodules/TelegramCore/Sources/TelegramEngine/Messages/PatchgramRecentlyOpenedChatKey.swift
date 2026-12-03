import Foundation

// Foundation only: Tests/PatchgramRecentChats compiles this file on its own with swiftc.

/// One entry of the Recent Chats panel's history: a chat, or a forum topic inside it.
public struct PatchgramRecentlyOpenedChatKey: Hashable, CustomStringConvertible {
    public let peerId: Int64
    public let threadId: Int64?

    public init(peerId: Int64, threadId: Int64?) {
        self.peerId = peerId
        // No thread is ever numbered 0 (message ids and monoforum peer ids are non-zero), so 0
        // stands for "the chat itself" in the stored form.
        self.threadId = threadId == 0 ? nil : threadId
    }

    /// The ordered-item-list id: 16 bytes, the peer id then the thread id (0 for the chat), big-endian.
    public var data: Data {
        var data = Data(capacity: 16)
        withUnsafeBytes(of: self.peerId.bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: (self.threadId ?? 0).bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    public init?(data: Data) {
        guard data.count == 16 else {
            return nil
        }
        let bytes = [UInt8](data)
        func int64(_ offset: Int) -> Int64 {
            var value: UInt64 = 0
            for index in offset ..< offset + 8 {
                value = (value << 8) | UInt64(bytes[index])
            }
            return Int64(bitPattern: value)
        }
        let peerId = int64(0)
        guard peerId != 0 else {
            return nil
        }
        self.init(peerId: peerId, threadId: int64(8))
    }

    public var description: String {
        return "\(self.peerId):\(self.threadId ?? 0)"
    }
}

public enum PatchgramRecentlyOpenedChatsPolicy {
    /// How many opens are remembered. Larger than the panel, so a chat type or archive filter still
    /// leaves it full.
    public static let storedLimit = 50
    /// How many chats the panel shows.
    public static let displayedLimit = 25

    /// The panel's contents: the opened chats in the order they were last opened, keeping only those
    /// that are still available (exist, not left, pass the panel's filters). Message activity plays
    /// no part, so a new message never moves a chat.
    public static func ordered<Item>(opened: [PatchgramRecentlyOpenedChatKey], available: [PatchgramRecentlyOpenedChatKey: Item], limit: Int = PatchgramRecentlyOpenedChatsPolicy.displayedLimit) -> [Item] {
        var result: [Item] = []
        var seen = Set<PatchgramRecentlyOpenedChatKey>()
        for key in opened {
            if result.count >= limit {
                break
            }
            guard seen.insert(key).inserted, let item = available[key] else {
                continue
            }
            result.append(item)
        }
        return result
    }
}
