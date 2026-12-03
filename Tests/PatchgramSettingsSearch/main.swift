import Foundation

struct Entry: Equatable {
    let id: Int
    let section: Int
    let title: String?
    var isHeader = false
}

let index = PatchgramSettingsSearchIndex()
var builds = 0
func filter(_ entries: [Entry], _ query: String) -> [Int] {
    return index.filter(entries: entries, query: query, id: { $0.id }, section: { $0.section }, content: { entry in
        builds += 1
        guard let title = entry.title else { return nil }
        return entry.isHeader ? .sectionHeader(title) : .row(title)
    }).map { $0.id }
}

let rows = [
    Entry(id: 0, section: 1, title: "CHAT FOLDERS", isHeader: true),
    Entry(id: 1, section: 1, title: "Hide All Chats"),
    Entry(id: 2, section: 1, title: "Open Last Folder"),
    Entry(id: 3, section: 1, title: nil),
    Entry(id: 4, section: 2, title: "REACTIONS", isHeader: true),
    Entry(id: 5, section: 2, title: "Double Tap"),
    Entry(id: 6, section: 3, title: "ПАПКИ ЧАТОВ", isHeader: true),
    Entry(id: 7, section: 3, title: "Скрыть все чаты")
]
precondition(filter(rows, "") == rows.map { $0.id })
precondition(builds == rows.count)
precondition(filter(rows, "  CHAT FOLDERS\n") == [1, 2])
precondition(filter(rows, "last folder") == [2])
precondition(filter(rows, "Папки") == [7])
precondition(filter(rows, "double") == [5])
precondition(filter(rows, "unmatched") == [])
precondition(builds == rows.count, "Typing must not reconstruct cached UI items, including footers")

let reordered = [rows[1], rows[2], rows[0]]
precondition(filter(reordered, "folders") == [1, 2], "Section lookup must not depend on header ordering")
let withoutHeader = [rows[1], rows[2]]
precondition(filter(withoutHeader, "folders") == [], "Removed headers must not keep matching")
let freeRows = [rows[0], rows[1]]
precondition(filter(freeRows, "folders") == [1], "Unavailable rows must not leak from the cache")

var changed = freeRows
changed[0] = Entry(id: 0, section: 1, title: "GROUPING", isHeader: true)
let beforeChange = builds
precondition(filter(changed, "grouping") == [1])
precondition(builds == beforeChange + 1, "Only changed entries need rebuilding")
precondition(filter(changed, "folders") == [])
index.invalidate()
let beforeInvalidation = builds
precondition(filter(changed, "hide") == [1])
precondition(builds == beforeInvalidation + changed.count, "Presentation changes must invalidate every cached title")
print("PatchgramSettingsSearch checks passed")
