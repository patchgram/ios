import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// A community shown as one chat takes its chats out of the chat list, so the Recent Chats panel reads
/// them from the community instead. These are the chats the chat list would otherwise show.
final class PatchgramRecentCommunityChatsTests: XCTestCase {
    private let communityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(100))
    private let otherCommunityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(101))

    private func channel(participationStatus: TelegramChannelParticipationStatus = .member, linkedCommunityId: PeerId?) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(200)), accessHash: nil, title: "Chat", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: participationStatus, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: linkedCommunityId)
    }

    func testAJoinedChatOfTheCommunityIsListed() {
        XCTAssertTrue(patchgramIsRecentChatOfCollapsedCommunity(self.channel(linkedCommunityId: self.communityId), communityId: self.communityId))
    }

    func testAChatTheUserLeftIsNotListed() {
        XCTAssertFalse(patchgramIsRecentChatOfCollapsedCommunity(self.channel(participationStatus: .left, linkedCommunityId: self.communityId), communityId: self.communityId))
    }

    func testAChatOfAnotherCommunityIsNotListed() {
        XCTAssertFalse(patchgramIsRecentChatOfCollapsedCommunity(self.channel(linkedCommunityId: self.otherCommunityId), communityId: self.communityId))
        XCTAssertFalse(patchgramIsRecentChatOfCollapsedCommunity(self.channel(linkedCommunityId: nil), communityId: self.communityId))
    }

    func testABasicGroupStaysInTheChatList() {
        let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(300)), title: "Group", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertFalse(patchgramIsRecentChatOfCollapsedCommunity(group, communityId: self.communityId))
    }
}
