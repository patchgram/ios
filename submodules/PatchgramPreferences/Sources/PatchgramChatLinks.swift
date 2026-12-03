import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences

public struct PatchgramChatLink: Codable, Hashable {
    public let source: AccountRecordId
    public let destination: AccountRecordId
    public let peerId: EnginePeer.Id

    public init(source: AccountRecordId, destination: AccountRecordId, peerId: EnginePeer.Id) {
        self.source = source
        self.destination = destination
        self.peerId = peerId
    }

    public func isAvailable(accountIds: Set<AccountRecordId>, accountPeerIds: Set<EnginePeer.Id>) -> Bool {
        return source != destination && accountIds.contains(source) && accountIds.contains(destination)
            && !accountPeerIds.contains(peerId)
            && peerId.namespace != Namespaces.Peer.SecretChat
    }
}

/// A linked chat pinned in the destination account's list. The chat lives in another account's
/// database, so neither `messages.toggleDialogPin` nor a folder's pinned peers can hold it: the pin
/// is kept on this device only.
///
/// It is placed relative to the destination's own pinned chats: directly above `anchorPeerId` when
/// that chat is pinned in the same list, and below all of them otherwise. Pins sharing an anchor keep
/// the order of `PatchgramChatLinksState.pins`, first on top.
public struct PatchgramChatLinkPin: Codable, Equatable {
    public var link: PatchgramChatLink
    /// `PatchgramChatLinksState.allChatsFilterId` for All Chats, otherwise the destination's folder id.
    public var filterId: Int32
    public var anchorPeerId: EnginePeer.Id?

    public init(link: PatchgramChatLink, filterId: Int32, anchorPeerId: EnginePeer.Id?) {
        self.link = link
        self.filterId = filterId
        self.anchorPeerId = anchorPeerId
    }
}

/// A linked chat added to one of the destination account's folders. Folders are server-side
/// (`dialogFilters`) and can only name the account's own peers, so membership is kept on this device.
public struct PatchgramChatLinkFolderEntry: Codable, Hashable {
    public var link: PatchgramChatLink
    public var filterId: Int32

    public init(link: PatchgramChatLink, filterId: Int32) {
        self.link = link
        self.filterId = filterId
    }
}

public struct PatchgramChatLinksState: Codable, Equatable {
    /// The id `ChatListFilter.allChats` reports, used here for the main list.
    public static let allChatsFilterId: Int32 = 0

    public var links: [PatchgramChatLink] = []
    public var pins: [PatchgramChatLinkPin] = []
    public var folderEntries: [PatchgramChatLinkFolderEntry] = []

    private enum CodingKeys: String, CodingKey {
        case links
        case pins
        case folderEntries
    }

    public init() {
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.links = try container.decodeIfPresent([PatchgramChatLink].self, forKey: .links) ?? []
        self.pins = try container.decodeIfPresent([PatchgramChatLinkPin].self, forKey: .pins) ?? []
        self.folderEntries = try container.decodeIfPresent([PatchgramChatLinkFolderEntry].self, forKey: .folderEntries) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.links, forKey: .links)
        try container.encode(self.pins, forKey: .pins)
        try container.encode(self.folderEntries, forKey: .folderEntries)
    }

    // MARK: Pins

    public func pins(destination: AccountRecordId, filterId: Int32) -> [PatchgramChatLinkPin] {
        return self.pins.filter { $0.link.destination == destination && $0.filterId == filterId }
    }

    public func isPinned(_ link: PatchgramChatLink, filterId: Int32) -> Bool {
        return self.pins.contains(where: { $0.link == link && $0.filterId == filterId })
    }

    /// Pinning puts the chat on top of the pinned chats, as Telegram does: above `topPinnedPeerId`,
    /// the destination's topmost pinned chat in that list, and above the linked chats already there.
    public mutating func setPinned(_ link: PatchgramChatLink, filterId: Int32, pinned: Bool, topPinnedPeerId: EnginePeer.Id?) {
        self.pins.removeAll(where: { $0.link == link && $0.filterId == filterId })
        if pinned && self.links.contains(link) {
            self.pins.insert(PatchgramChatLinkPin(link: link, filterId: filterId, anchorPeerId: topPinnedPeerId), at: 0)
        }
    }

    /// Replaces the order of the pins of one list. `ordered` lists them top to bottom with their new
    /// anchors; pins of that list it leaves out keep their anchors and go after it.
    public mutating func reorderPins(destination: AccountRecordId, filterId: Int32, ordered: [PatchgramChatLinkPin]) {
        let isInList: (PatchgramChatLinkPin) -> Bool = { $0.link.destination == destination && $0.filterId == filterId }
        let orderedLinks = Set(ordered.map(\.link))
        let links = self.links
        let rest = self.pins.filter { isInList($0) && !orderedLinks.contains($0.link) }
        var updated = self.pins.filter { !isInList($0) }
        updated.append(contentsOf: ordered.filter { pin in isInList(pin) && links.contains(pin.link) })
        updated.append(contentsOf: rest)
        self.pins = updated
    }

    // MARK: Folders

    public func folderEntries(destination: AccountRecordId, filterId: Int32) -> [PatchgramChatLink] {
        return self.folderEntries.filter { $0.link.destination == destination && $0.filterId == filterId }.map(\.link)
    }

    public func isInFolder(_ link: PatchgramChatLink, filterId: Int32) -> Bool {
        return self.folderEntries.contains(PatchgramChatLinkFolderEntry(link: link, filterId: filterId))
    }

    /// Leaving a folder also unpins the chat there, as removing a chat from a folder does natively.
    public mutating func setInFolder(_ link: PatchgramChatLink, filterId: Int32, included: Bool) {
        let entry = PatchgramChatLinkFolderEntry(link: link, filterId: filterId)
        if included {
            if self.links.contains(link) && !self.folderEntries.contains(entry) {
                self.folderEntries.append(entry)
            }
        } else {
            self.folderEntries.removeAll(where: { $0 == entry })
            self.pins.removeAll(where: { $0.link == link && $0.filterId == filterId })
        }
    }

    // MARK: Removal

    /// Unlinking drops every pin and folder entry of the link with it.
    public mutating func removeLink(_ link: PatchgramChatLink) {
        self.links.removeAll(where: { $0 == link })
        self.pins.removeAll(where: { $0.link == link })
        self.folderEntries.removeAll(where: { $0.link == link })
    }

    /// Drops what refers to an account that is no longer signed in, as either end of a link.
    public mutating func removeAccounts(notIn accountIds: Set<AccountRecordId>) {
        let isGone: (PatchgramChatLink) -> Bool = { !accountIds.contains($0.source) || !accountIds.contains($0.destination) }
        self.links.removeAll(where: isGone)
        let links = self.links
        self.pins.removeAll(where: { !links.contains($0.link) })
        self.folderEntries.removeAll(where: { !links.contains($0.link) })
    }

    /// Drops the pins and entries of folders the destination no longer has. All Chats always exists.
    public mutating func removeFolders(destination: AccountRecordId, notIn filterIds: Set<Int32>) {
        let isGone: (PatchgramChatLink, Int32) -> Bool = { link, filterId in
            return link.destination == destination && filterId != PatchgramChatLinksState.allChatsFilterId && !filterIds.contains(filterId)
        }
        self.pins.removeAll(where: { isGone($0.link, $0.filterId) })
        self.folderEntries.removeAll(where: { isGone($0.link, $0.filterId) })
    }

    // MARK: Storage

    public static func observe(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<(Bool, [PatchgramChatLink]), NoError> {
        return self.observeState(accountManager: accountManager)
        |> map { enabled, state in
            return (enabled, state.links)
        }
        |> distinctUntilChanged(isEqual: { $0.0 == $1.0 && $0.1 == $1.1 })
    }

    public static func observeState(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<(Bool, PatchgramChatLinksState), NoError> {
        let settingsKey = ApplicationSpecificSharedDataKeys.patchgramSettings
        let linksKey = ApplicationSpecificSharedDataKeys.patchgramChatLinks
        return accountManager.sharedData(keys: [settingsKey, linksKey])
        |> map { view in
            let enabled = view.entries[settingsKey]?.get(PatchgramSettings.self)?.chatLinksEnabled ?? false
            let state = view.entries[linksKey]?.get(PatchgramChatLinksState.self) ?? PatchgramChatLinksState()
            return (enabled, state)
        }
        |> distinctUntilChanged(isEqual: { $0.0 == $1.0 && $0.1 == $1.1 })
    }

    public static func update(accountManager: AccountManager<TelegramAccountManagerTypes>, _ update: @escaping (inout [PatchgramChatLink]) -> Void) -> Signal<Void, NoError> {
        return self.updateState(accountManager: accountManager) { state in
            update(&state.links)
            // Keep pins and folder entries from outliving a link removed through this path.
            let links = state.links
            state.pins.removeAll(where: { !links.contains($0.link) })
            state.folderEntries.removeAll(where: { !links.contains($0.link) })
        }
    }

    public static func updateState(accountManager: AccountManager<TelegramAccountManagerTypes>, _ update: @escaping (inout PatchgramChatLinksState) -> Void) -> Signal<Void, NoError> {
        return accountManager.transaction { transaction -> Void in
            transaction.updateSharedData(ApplicationSpecificSharedDataKeys.patchgramChatLinks, { entry in
                var state = entry?.get(PatchgramChatLinksState.self) ?? PatchgramChatLinksState()
                update(&state)
                return SharedPreferencesEntry(state)
            })
        }
    }

    /// Clears links, pins and folder entries of accounts whose records are gone (logged out).
    /// Reads the records in the same transaction, so it can never race a login.
    public static func removeLoggedOutAccounts(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Void, NoError> {
        return accountManager.transaction { transaction -> Void in
            let records = transaction.getRecords()
            let accountIds = Set(records.filter { record in
                return !record.attributes.contains(where: { attribute in
                    if case .loggedOut = attribute {
                        return true
                    }
                    return false
                })
            }.map(\.id))
            transaction.updateSharedData(ApplicationSpecificSharedDataKeys.patchgramChatLinks, { entry in
                guard var state = entry?.get(PatchgramChatLinksState.self) else {
                    return entry
                }
                let previous = state
                state.removeAccounts(notIn: accountIds)
                if state == previous {
                    return entry
                }
                return SharedPreferencesEntry(state)
            })
        }
    }
}
