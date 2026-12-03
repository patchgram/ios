import Foundation

struct Channel { let id: Int; let isForumOrMonoForum: Bool }
enum Peer {
    case user(Int), community(Int), channel(Channel), secretChat(Int)
    var id: Int {
        switch self {
        case let .user(id), let .community(id), let .secretChat(id): return id
        case let .channel(value): return value.id
        }
    }
}
struct State {
    var editing = true
    var selectedPeerIds: Set<Int>
    var selectedPeerMap: [Int: Peer]
    var foundPeers: [(Peer, Peer?)] = []
}
final class ChatList {
    var selectionLimit: Int32 = 10
    var state: State
    init(_ ids: Set<Int>) {
        self.state = State(selectedPeerIds: ids, selectedPeerMap: Dictionary(uniqueKeysWithValues: ids.map { ($0, .user($0)) }))
    }
    func updateState(_ f: (State) -> State) { self.state = f(self.state) }
}
func toggle(_ list: ChatList, peer: Peer, chatPeer: Peer? = nil, threadId: Int64? = nil) -> (updated: Bool, reached: Bool, ignored: Bool) {
    let chatListNode: ChatList? = list
    var updated = false
    var count = 0
    var ignoredSelectionContainer = false
    var reachedSelectionLimit = false
    // PRODUCTION_UPDATE
    _ = count
    return (updated, reachedSelectionLimit, ignoredSelectionContainer)
}
var checks = 0, failures = 0
func expect(_ condition: Bool, _ label: String) {
    checks += 1
    if !condition { failures += 1; print("FAIL: \(label)") }
}
let full = ChatList(Set(1...10))
let denied = toggle(full, peer: .user(11))
expect(full.state.selectedPeerIds == Set(1...10), "eleventh search result must not change selection")
expect(full.state.selectedPeerMap[11] == nil && full.state.foundPeers.isEmpty, "rejected result must not modify peer data")
expect(denied.reached && !denied.updated, "limit feedback without closing search or submitting")
let removed = toggle(full, peer: .user(5))
expect(!removed.reached && removed.updated && !full.state.selectedPeerIds.contains(5), "deselection allowed at maximum")
let added = toggle(full, peer: .user(11))
expect(!added.reached && added.updated && full.state.selectedPeerIds.count == 10, "replacement user accepted after deselection")
expect(full.state.selectedPeerMap[11]?.id == 11, "accepted result retains resolved peer")
let ignored = toggle(full, peer: .community(12))
expect(ignored.ignored && !ignored.updated && !ignored.reached, "community container stays ignored")
let forum = toggle(full, peer: .channel(Channel(id: 13, isForumOrMonoForum: true)))
expect(forum.ignored && !forum.reached, "forum container stays ignored")
let single = ChatList([])
single.state.editing = false
let singleResult = toggle(single, peer: .user(1))
expect(!singleResult.updated && !singleResult.reached && single.state.selectedPeerIds.isEmpty, "single-selection path remains delegated")
if failures > 0 { print("\(failures) failures / \(checks) checks"); exit(1) }
print("PASS: \(checks) search selection limits, deselection and unchanged container paths")
