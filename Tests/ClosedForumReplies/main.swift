import Foundation
struct PeerValue { let id: Int64 }
enum EnginePeer {
    typealias Id = Int64
    case user(PeerValue), channel(PeerValue), legacyGroup(PeerValue), community(PeerValue), secretChat(PeerValue)
    var id: Int64 { switch self { case let .user(p), let .channel(p), let .legacyGroup(p), let .community(p), let .secretChat(p): return p.id } }
}
for closed in [false, true] {
    for owner in [false, true] {
        for creator in [false, true] {
            for manager in [false, true] {
                assert(canWriteToForumReplyTopic(isClosed: closed, isOwnedByMe: owner, isCreator: creator, canManageTopics: manager) == (!closed || owner || creator || manager))
            }
        }
    }
}
for author in [EnginePeer.user(PeerValue(id: 2)), .channel(PeerValue(id: 3)), .legacyGroup(PeerValue(id: 4))] {
    assert(suggestedReplyPeers(author: author, accountPeerId: 1).map(\.id) == [author.id])
}
assert(suggestedReplyPeers(author: .user(PeerValue(id: 1)), accountPeerId: 1).isEmpty)
assert(suggestedReplyPeers(author: nil, accountPeerId: 1).isEmpty)
print("PASS: closed forum topic permission matrix and preferred user/chat reply destinations")

struct CopyState { let copyProtectionEnabled: Bool }
struct CopyMessage { let protected: Bool; func isCopyProtected() -> Bool { protected } }
for topicWritable in [false, true] {
    for protected in [false, true] {
        assert(menuAllowsReply(canReply: true, topicAllowsWriting: topicWritable, chatPresentationInterfaceState: CopyState(copyProtectionEnabled: protected), message: CopyMessage(protected: false)) == (topicWritable || !protected))
        assert(menuAllowsReply(canReply: true, topicAllowsWriting: topicWritable, chatPresentationInterfaceState: CopyState(copyProtectionEnabled: false), message: CopyMessage(protected: protected)) == (topicWritable || !protected))
    }
}
assert(!menuAllowsReply(canReply: false, topicAllowsWriting: true, chatPresentationInterfaceState: CopyState(copyProtectionEnabled: false), message: CopyMessage(protected: false)))
print("PASS: message menu preserves protected-topic restrictions and other reply exclusions")
