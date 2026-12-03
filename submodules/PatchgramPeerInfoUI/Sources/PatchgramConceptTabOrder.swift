/// Keep Concepts after Gifts while respecting Stories as the main profile tab.
public func patchgramConceptTabOrder<Key: Equatable>(_ panes: [Key], gifts: Key, concepts: Key, stories: Key) -> [Key] {
    guard panes.contains(concepts) else { return panes }
    let preferred = panes.first == stories ? [stories, gifts, concepts] : [gifts, concepts, stories]
    let group = preferred.filter { panes.contains($0) }
    guard let firstIndex = panes.firstIndex(where: { group.contains($0) }) else { return panes }
    var result = panes.filter { !group.contains($0) }
    result.insert(contentsOf: group, at: firstIndex)
    return result
}
