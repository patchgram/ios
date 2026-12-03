import Foundation

struct PatchgramRecentMessagePosition: Codable, Equatable {
    let timestamp: Int32
    let namespace: Int32
    let id: Int32

    func isNewer(than previous: Self) -> Bool {
        if self.namespace == previous.namespace {
            return self.id > previous.id
        }
        // A pending outgoing message has a local namespace. A server message arriving in the
        // same second must still be able to bring the chat back.
        return self.timestamp >= previous.timestamp
    }
}

/// Local to the recent-chats strip; never changes Telegram's chat list, archive or search history.
final class PatchgramRecentChatsDismissals {
    private let defaults: UserDefaults
    private let key: String
    private var positions: [String: PatchgramRecentMessagePosition]

    init(accountId: Int64, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.key = "patchgram.recentChats.hidden.\(accountId)"
        if let data = defaults.data(forKey: self.key),
           let positions = try? JSONDecoder().decode([String: PatchgramRecentMessagePosition].self, from: data) {
            self.positions = positions
        } else {
            self.positions = [:]
        }
    }

    func hide(id: String, at position: PatchgramRecentMessagePosition) {
        self.positions[id] = position
        self.save()
    }

    func isHidden(id: String, incomingMessages: [PatchgramRecentMessagePosition]) -> Bool {
        guard let previous = self.positions[id] else { return false }
        guard incomingMessages.contains(where: { $0.isNewer(than: previous) }) else { return true }
        self.positions.removeValue(forKey: id)
        self.save()
        return false
    }

    private func save() {
        if let data = try? JSONEncoder().encode(self.positions) {
            self.defaults.set(data, forKey: self.key)
        }
    }
}
