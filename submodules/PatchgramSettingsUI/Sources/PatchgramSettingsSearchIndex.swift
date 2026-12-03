import Foundation

/// Per-screen text index. Only changed entries need their UI item built; queries use cached
/// row and section titles, including cached non-searchable entries.
final class PatchgramSettingsSearchIndex {
    enum Content {
        case row(String)
        case sectionHeader(String)
    }

    private struct CachedContent {
        let entry: Any
        let content: Content?
    }
    private var contents: [AnyHashable: CachedContent] = [:]

    func invalidate() {
        self.contents.removeAll()
    }

    func filter<Entry: Equatable, Id: Hashable, Section: Hashable>(entries: [Entry], query: String, id: (Entry) -> Id, section: (Entry) -> Section, content: (Entry) -> Content?) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var currentIds = Set<AnyHashable>()
        var matchingSections = Set<Section>()
        var indexedEntries: [(Entry, Content?)] = []
        for entry in entries {
            let key = AnyHashable(id(entry))
            currentIds.insert(key)
            let cached: CachedContent
            if let previous = self.contents[key], let previousEntry = previous.entry as? Entry, previousEntry == entry {
                cached = previous
            } else {
                let normalizedContent: Content?
                switch content(entry) {
                case let .row(title):
                    normalizedContent = .row(title.lowercased())
                case let .sectionHeader(title):
                    normalizedContent = .sectionHeader(title.lowercased())
                case nil:
                    normalizedContent = nil
                }
                cached = CachedContent(entry: entry, content: normalizedContent)
                self.contents[key] = cached
            }
            indexedEntries.append((entry, cached.content))
            if case let .sectionHeader(title) = cached.content, title.contains(query) {
                matchingSections.insert(section(entry))
            }
        }
        // Removed/paid-only rows and headers cannot survive changes to settings or access.
        self.contents = self.contents.filter { currentIds.contains($0.key) }
        if query.isEmpty {
            return entries
        }
        return indexedEntries.compactMap { entry, content in
            guard case let .row(title) = content else {
                return nil
            }
            return title.contains(query) || matchingSections.contains(section(entry)) ? entry : nil
        }
    }
}
