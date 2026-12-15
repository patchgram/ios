import Foundation

/// What the gift grid's search looks through: every gift's text and number, in the order of the grid.
///
/// Making the text of every gift is work for the whole list, and the list is replaced on each change of the gifts (a
/// page loaded, a pin, a reorder), nearly always with nothing searched. So `setItems` only remembers the list, and the
/// entries are made from it when a query asks for them. They come from the list as it was set, whatever the grid holds
/// by then.
struct GiftSearchIndex<Item> {
    struct Entry: Equatable {
        let index: Int
        let text: String
        let number: Int32?
    }

    private let describe: (Item) -> (text: String, number: Int32?)
    private var pendingItems: [Item]?
    private var currentEntries: [Entry] = []

    /// `describe` makes a gift's lowercase search text and its number.
    init(describe: @escaping (Item) -> (text: String, number: Int32?)) {
        self.describe = describe
    }

    mutating func setItems(_ items: [Item]) {
        self.pendingItems = items
    }

    mutating func entries() -> [Entry] {
        if let pendingItems = self.pendingItems {
            self.pendingItems = nil
            self.currentEntries = pendingItems.enumerated().map { index, item in
                let data = self.describe(item)
                return Entry(index: index, text: data.text, number: data.number)
            }
        }
        return self.currentEntries
    }

    /// The indices of the gifts a trimmed lowercase query finds: the one with exactly that number first, then in order.
    static func matches(_ entries: [Entry], query: String) -> [Int] {
        let numberQuery: Int32? = {
            let value = query.hasPrefix("#") ? String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : query
            return Int32(value)
        }()
        return entries.compactMap { item -> (index: Int, exactNumber: Bool)? in
            guard item.text.contains(query) else {
                return nil
            }
            return (index: item.index, exactNumber: numberQuery != nil && item.number == numberQuery)
        }.sorted { lhs, rhs in
            if lhs.exactNumber != rhs.exactNumber {
                return lhs.exactNumber
            }
            return lhs.index < rhs.index
        }.map { $0.index }
    }
}
