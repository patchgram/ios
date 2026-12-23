import Foundation
import Postbox

// Account-local acknowledgement state. Server unread counts are not acknowledgements: when
// receipts are withheld they continue to include notifications dismissed on this device.
let patchgramLocalNotificationsPreferencesKey = ValueBoxKey("patchgram.localNotificationReads.v1")

private struct PatchgramLocalNotificationEntry: Codable, Equatable {
    var peerId: Int64
    var threadId: Int64?
    var tag: UInt32
    var clearedThrough: Int32?
    var messages: [String: Int32] = [:]
    var revision: Int64 = 0
    var pending: Bool = false
    var serverCount: Int32?
    var serverMaxId: Int32?

    var hasReadState: Bool { self.clearedThrough != nil || !self.messages.isEmpty }
}

private struct PatchgramLocalNotificationState: Codable {
    var entries: [String: PatchgramLocalNotificationEntry] = [:]
}

// AdaptedPostboxEncoder supports signed integers and arrays of keyed objects,
// but not UInt32 or arbitrary String-keyed dictionaries. Keep the in-memory
// lookup tables while explicitly encoding a Postbox-compatible representation.
extension PatchgramLocalNotificationEntry {
    private struct StoredMessage: Codable {
        let id: String
        let timestamp: Int32
    }

    private enum CodingKeys: String, CodingKey {
        case peerId, threadId, tag, clearedThrough, messages, revision, pending, serverCount, serverMaxId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.peerId = try container.decode(Int64.self, forKey: .peerId)
        self.threadId = try container.decodeIfPresent(Int64.self, forKey: .threadId)
        self.tag = UInt32(bitPattern: try container.decode(Int32.self, forKey: .tag))
        self.clearedThrough = try container.decodeIfPresent(Int32.self, forKey: .clearedThrough)
        self.messages = [:]
        for message in try container.decode([StoredMessage].self, forKey: .messages) {
            self.messages[message.id] = max(self.messages[message.id] ?? Int32.min, message.timestamp)
        }
        self.revision = try container.decode(Int64.self, forKey: .revision)
        self.pending = try container.decode(Bool.self, forKey: .pending)
        self.serverCount = try container.decodeIfPresent(Int32.self, forKey: .serverCount)
        self.serverMaxId = try container.decodeIfPresent(Int32.self, forKey: .serverMaxId)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.peerId, forKey: .peerId)
        try container.encodeIfPresent(self.threadId, forKey: .threadId)
        try container.encode(Int32(bitPattern: self.tag), forKey: .tag)
        try container.encodeIfPresent(self.clearedThrough, forKey: .clearedThrough)
        try container.encode(self.messages.keys.sorted().map { StoredMessage(id: $0, timestamp: self.messages[$0]!) }, forKey: .messages)
        try container.encode(self.revision, forKey: .revision)
        try container.encode(self.pending, forKey: .pending)
        try container.encodeIfPresent(self.serverCount, forKey: .serverCount)
        try container.encodeIfPresent(self.serverMaxId, forKey: .serverMaxId)
    }
}

extension PatchgramLocalNotificationState {
    private struct StoredEntry: Codable {
        let key: String
        let value: PatchgramLocalNotificationEntry
    }

    private enum CodingKeys: String, CodingKey {
        case version, entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The old unversioned format could only write an empty state: any entry
        // trapped on its UInt32 tag. Avoid decoding its unsupported dictionary.
        guard let version = try container.decodeIfPresent(Int32.self, forKey: .version) else {
            self.entries = [:]
            return
        }
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unsupported local notification state version")
        }
        self.entries = [:]
        for entry in try container.decode([StoredEntry].self, forKey: .entries) {
            self.entries[entry.key] = entry.value
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Int32(1), forKey: .version)
        try container.encode(self.entries.keys.sorted().map { StoredEntry(key: $0, value: self.entries[$0]!) }, forKey: .entries)
    }
}

/// The decoded state of each account's stored entry, by the entry's identity. One slot for all accounts was decoded
/// again on every switch between two signed-in accounts, and a save stores its own entry with the state it was made
/// from, so the next read does not decode what was just encoded.
private final class PatchgramLocalNotificationCache {
    private final class Slot {
        weak var entry: PreferencesEntry?
        let state: PatchgramLocalNotificationState

        init(entry: PreferencesEntry, state: PatchgramLocalNotificationState) {
            self.entry = entry
            self.state = state
        }
    }

    let lock = NSLock()
    private var slots: [ObjectIdentifier: Slot] = [:]

    func state(for entry: PreferencesEntry) -> PatchgramLocalNotificationState? {
        guard let slot = self.slots[ObjectIdentifier(entry)], slot.entry === entry else {
            return nil
        }
        return slot.state
    }

    func store(_ state: PatchgramLocalNotificationState, for entry: PreferencesEntry) {
        self.slots = self.slots.filter { $0.value.entry != nil }
        self.slots[ObjectIdentifier(entry)] = Slot(entry: entry, state: state)
    }
}

private let notificationCache = PatchgramLocalNotificationCache()

struct PatchgramLocalNotificationValidation {
    let peerId: PeerId
    let threadId: Int64?
    let kind: MessageCounterKind
    let revision: Int64
}

// Entries are stored under the message tag bit the kind had before the counter index replaced the unseen tags
// (mentions 1 << 5, reactions 1 << 11), so entries written by older builds keep their meaning.
private let legacyMentionTagRawValue: UInt32 = 1 << 5
private let legacyReactionTagRawValue: UInt32 = 1 << 11

private func storedTag(_ kind: MessageCounterKind) -> UInt32? {
    if kind == .mention {
        return legacyMentionTagRawValue
    } else if kind == .reaction {
        return legacyReactionTagRawValue
    } else {
        return nil
    }
}

private func storedKind(_ tag: UInt32) -> MessageCounterKind? {
    if tag == legacyMentionTagRawValue {
        return .mention
    } else if tag == legacyReactionTagRawValue {
        return .reaction
    } else {
        return nil
    }
}

private func notificationKey(peerId: PeerId, threadId: Int64?, tag: UInt32) -> String {
    return "\(peerId.toInt64()):\(threadId.map(String.init) ?? "all"):\(tag)"
}

private func notificationState(_ transaction: Transaction) -> PatchgramLocalNotificationState {
    guard let entry = transaction.getPreferencesEntry(key: patchgramLocalNotificationsPreferencesKey) else {
        return PatchgramLocalNotificationState()
    }
    notificationCache.lock.lock()
    defer { notificationCache.lock.unlock() }
    if let state = notificationCache.state(for: entry) {
        return state
    }
    let state = entry.get(PatchgramLocalNotificationState.self) ?? PatchgramLocalNotificationState()
    notificationCache.store(state, for: entry)
    return state
}

private func saveNotificationState(_ transaction: Transaction, _ state: PatchgramLocalNotificationState) {
    guard let entry = PreferencesEntry(state) else {
        return
    }
    transaction.updatePreferencesEntry(key: patchgramLocalNotificationsPreferencesKey, { _ in entry })
    notificationCache.lock.lock()
    notificationCache.store(state, for: entry)
    notificationCache.lock.unlock()
}

private func notificationEntry(peerId: PeerId, threadId: Int64?, tag: UInt32) -> PatchgramLocalNotificationEntry {
    return PatchgramLocalNotificationEntry(peerId: peerId.toInt64(), threadId: threadId, tag: tag)
}

private func notificationEntries(_ state: PatchgramLocalNotificationState, peerId: PeerId, threadId: Int64?, tag: UInt32) -> [PatchgramLocalNotificationEntry] {
    return state.entries.values.filter {
        $0.peerId == peerId.toInt64() && $0.tag == tag && ($0.threadId == nil || $0.threadId == threadId)
    }
}

private func hasNotificationOverlay(_ state: PatchgramLocalNotificationState, peerId: PeerId, threadId: Int64?, tag: UInt32) -> Bool {
    if threadId == nil {
        return state.entries.values.contains { $0.peerId == peerId.toInt64() && $0.tag == tag }
    }
    return notificationEntries(state, peerId: peerId, threadId: threadId, tag: tag).contains { $0.hasReadState || $0.threadId == threadId }
}

private func markNotificationValidation(_ state: inout PatchgramLocalNotificationState, peerId: PeerId, threadId: Int64?, tag: UInt32) {
    let key = notificationKey(peerId: peerId, threadId: threadId, tag: tag)
    var entry = state.entries[key] ?? notificationEntry(peerId: peerId, threadId: threadId, tag: tag)
    entry.revision += 1
    entry.pending = true
    state.entries[key] = entry
}

func patchgramRecordLocalNotificationRead(transaction: Transaction, message: Message, kind: MessageCounterKind, timestamp: Int32? = nil) {
    guard message.id.namespace == Namespaces.Message.Cloud,
          PatchgramRuntime.alwaysOffline || PatchgramRuntime.shouldSuppressMessageReadReceipts(peerId: message.id.peerId.toInt64()),
          let tag = storedTag(kind) else { return }
    var state = notificationState(transaction)
    let key = notificationKey(peerId: message.id.peerId, threadId: message.threadId, tag: tag)
    var entry = state.entries[key] ?? notificationEntry(peerId: message.id.peerId, threadId: message.threadId, tag: tag)
    var timestamp = timestamp ?? Int32(Date().timeIntervalSince1970)
    if kind == .reaction {
        for attribute in message.attributes {
            if let reactions = attribute as? ReactionsMessageAttribute {
                timestamp = max(timestamp, reactions.recentPeers.compactMap(\.timestamp).max() ?? timestamp)
            }
        }
    }
    let idKey = String(message.id.id)
    entry.messages[idKey] = max(entry.messages[idKey] ?? 0, timestamp)
    state.entries[key] = entry
    markNotificationValidation(&state, peerId: message.id.peerId, threadId: message.threadId, tag: tag)
    if message.threadId != nil {
        markNotificationValidation(&state, peerId: message.id.peerId, threadId: nil, tag: tag)
    }
    saveNotificationState(transaction, state)
}

func patchgramRecordAllLocalNotificationsRead(transaction: Transaction, peerId: PeerId, threadId: Int64?, kind: MessageCounterKind, timestamp: Int32) {
    guard peerId.namespace != Namespaces.Peer.SecretChat,
          PatchgramRuntime.alwaysOffline || PatchgramRuntime.shouldSuppressMessageReadReceipts(peerId: peerId.toInt64()),
          let tag = storedTag(kind) else { return }
    var state = notificationState(transaction)
    let key = notificationKey(peerId: peerId, threadId: threadId, tag: tag)
    var entry = state.entries[key] ?? notificationEntry(peerId: peerId, threadId: threadId, tag: tag)
    entry.clearedThrough = max(entry.clearedThrough ?? 0, timestamp)
    state.entries[key] = entry
    markNotificationValidation(&state, peerId: peerId, threadId: threadId, tag: tag)
    if threadId != nil {
        markNotificationValidation(&state, peerId: peerId, threadId: nil, tag: tag)
    }
    saveNotificationState(transaction, state)
}

/// What was read here of one message: by itself (`readAt`), or by a "Clear" of its chat or thread (`clearedThrough`).
private struct PatchgramLocalNotificationReads {
    var readAt: Int32?
    var clearedThrough: Int32?

    var isEmpty: Bool { self.readAt == nil && self.clearedThrough == nil }

    init(_ state: PatchgramLocalNotificationState, id: MessageId, threadId: Int64?, tag: UInt32) {
        let messageKey = String(id.id)
        for entry in state.entries.values where entry.peerId == id.peerId.toInt64() && entry.tag == tag {
            // A message's own read holds whichever thread it was recorded under.
            if let timestamp = entry.messages[messageKey] {
                self.readAt = max(self.readAt ?? timestamp, timestamp)
            }
            if entry.threadId == nil || entry.threadId == threadId, let timestamp = entry.clearedThrough {
                self.clearedThrough = max(self.clearedThrough ?? timestamp, timestamp)
            }
        }
    }
}

/// The date of an edit the sender made; the server also dates changes it does not show as edits (`edit_hide`: a
/// reaction, a button).
private func shownEditDate(_ attributes: [MessageAttribute]) -> Int32? {
    return attributes.compactMap { ($0 as? EditedMessageAttribute).flatMap { $0.isHidden ? nil : $0.date } }.max()
}

/// Whether an unread mention the server lists was read here. It goes on listing one whose receipt was withheld, and that
/// says nothing new, so one read by itself stays read whatever edits follow. One cleared with its chat does too, unless
/// an edit made after the clear added the mention: the copy stored here has none, or has it unread.
private func isMentionReadHere(transaction: Transaction, id: MessageId, message: StoreMessage, reads: PatchgramLocalNotificationReads) -> Bool {
    if reads.readAt != nil {
        return true
    }
    guard let clearedThrough = reads.clearedThrough, message.timestamp <= clearedThrough else {
        return false
    }
    guard let editDate = shownEditDate(message.attributes), editDate > clearedThrough, let stored = transaction.getMessage(id) else {
        return true
    }
    return stored.attributes.contains { attribute in
        if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute {
            return attribute.consumed || attribute.pending
        }
        return false
    }
}

/// The reactions with those read here seen: the ones made up to the read.
private func reactionsReadHere(_ reactions: ReactionsMessageAttribute, reads: PatchgramLocalNotificationReads) -> ReactionsMessageAttribute {
    guard let cutoff = [reads.readAt, reads.clearedThrough].compactMap({ $0 }).max() else {
        return reactions
    }
    let peers = reactions.recentPeers.map { peer -> ReactionsMessageAttribute.RecentPeer in
        var peer = peer
        if peer.isUnseen, (peer.timestamp ?? 0) <= cutoff {
            peer.isUnseen = false
        }
        return peer
    }
    return ReactionsMessageAttribute(canViewList: reactions.canViewList, isTags: reactions.isTags, reactions: reactions.reactions, recentPeers: peers, topPeers: reactions.topPeers)
}

/// A message stored again (a server copy, a fill) keeps the reads made here: its mention stays consumed and its reactions
/// seen, so the counter index (`messageCounterKinds`) does not count it again.
func patchgramFilterLocalNotifications(transaction: Transaction, message: StoreMessage) -> StoreMessage {
    guard case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud else { return message }
    let state = notificationState(transaction)
    if state.entries.isEmpty { return message }
    var attributes = message.attributes
    var changed = false
    for i in attributes.indices {
        if let attribute = attributes[i] as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed || attribute.pending {
            let reads = PatchgramLocalNotificationReads(state, id: id, threadId: message.threadId, tag: legacyMentionTagRawValue)
            if !reads.isEmpty, isMentionReadHere(transaction: transaction, id: id, message: message, reads: reads) {
                attributes[i] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                changed = true
            }
        } else if let reactions = attributes[i] as? ReactionsMessageAttribute, reactions.hasUnseen {
            let reads = PatchgramLocalNotificationReads(state, id: id, threadId: message.threadId, tag: legacyReactionTagRawValue)
            if !reads.isEmpty {
                attributes[i] = reactionsReadHere(reactions, reads: reads)
                changed = true
            }
        }
    }
    if !changed {
        return message
    }
    return StoreMessage(id: message.id, customStableId: message.customStableId, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo, authorId: message.authorId, text: message.text, attributes: attributes, media: message.media)
}

/// Whether an update's reactions of a message that is not stored hold an unseen one not read here.
func patchgramHasUnseenReactions(transaction: Transaction, id: MessageId, threadId: Int64?, reactions: ReactionsMessageAttribute) -> Bool {
    guard reactions.hasUnseen else {
        return false
    }
    let reads = PatchgramLocalNotificationReads(notificationState(transaction), id: id, threadId: threadId, tag: legacyReactionTagRawValue)
    return reactionsReadHere(reactions, reads: reads).hasUnseen
}

/// Whether the counter key keeps notifications dismissed here while receipts were withheld: the server's count for it
/// still includes them, so it is not taken (`patchgramLocalNotificationsHoldServerCount`).
func patchgramLocalNotificationsHoldsServerCount(transaction: Transaction, key: MessageCounterKey) -> Bool {
    guard key.peerId.namespace != Namespaces.Peer.SecretChat, let tag = storedTag(key.kind) else {
        return false
    }
    let state = notificationState(transaction)
    if state.entries.isEmpty {
        return false
    }
    return hasNotificationOverlay(state, peerId: key.peerId, threadId: key.threadId, tag: tag)
}

/// A server count for a key that keeps local dismissals is not written over what the key knows here; the key stays
/// confirmed as it is (its count is the stored notifications not dismissed here), and a count that differs from the last
/// one seen asks for a validation, which writes the exact count (`patchgramFinishLocalNotificationValidation`). True
/// when the write is held; a key without stats yet takes the server's count and asks for a validation.
func patchgramLocalNotificationsHoldServerCount(transaction: Transaction, key: MessageCounterKey, count: Int32, topMessageId: MessageId.Id) -> Bool {
    guard patchgramLocalNotificationsHoldsServerCount(transaction: transaction, key: key), let tag = storedTag(key.kind) else {
        return false
    }
    var state = notificationState(transaction)
    let entryKey = notificationKey(peerId: key.peerId, threadId: key.threadId, tag: tag)
    var entry = state.entries[entryKey] ?? notificationEntry(peerId: key.peerId, threadId: key.threadId, tag: tag)
    if entry.serverCount != count || entry.serverMaxId != topMessageId {
        entry.serverCount = count
        entry.serverMaxId = topMessageId
        entry.revision += 1
        entry.pending = true
        state.entries[entryKey] = entry
        saveNotificationState(transaction, state)
    }
    guard transaction.getMessageCounterStats(key) != nil else {
        return false
    }
    transaction.setMessageCounterConfirmed(key, confirmed: true)
    return true
}

/// Whether the server lists the scope's unread messages: a chat's always, a thread's only where the thread keeps a count
/// (`serverMessageCounterKinds`: a forum topic). In an ordinary group every message lies in a thread too (thread 1, or its
/// reply thread), for which the server answers an empty list whatever is unread there: such an answer says nothing, and
/// the chat's own validation covers the thread.
private func hasServerList(transaction: Transaction, peerId: PeerId, threadId: Int64?, kind: MessageCounterKind) -> Bool {
    return threadId == nil || serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId).contains(kind)
}

func patchgramPendingLocalNotificationValidations(transaction: Transaction, includeCompleted: Bool = false) -> [PatchgramLocalNotificationValidation] {
    return notificationState(transaction).entries.values.compactMap { entry in
        guard includeCompleted || entry.pending, let kind = storedKind(entry.tag) else { return nil }
        guard hasServerList(transaction: transaction, peerId: PeerId(entry.peerId), threadId: entry.threadId, kind: kind) else { return nil }
        return PatchgramLocalNotificationValidation(peerId: PeerId(entry.peerId), threadId: entry.threadId, kind: kind, revision: entry.revision)
    }
}

private func notificationEventDate(message: Message, kind: MessageCounterKind) -> Int32 {
    if kind == .reaction {
        return message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.flatMap { $0.recentPeers }.filter { $0.isUnseen }.compactMap(\.timestamp).max() ?? Int32.max
    } else {
        return max(message.timestamp, shownEditDate(message.attributes) ?? message.timestamp)
    }
}

/// `messageIds`: the scope's unread messages as the server lists them (all of its pages), stored meanwhile.
func patchgramFinishLocalNotificationValidation(transaction: Transaction, validation: PatchgramLocalNotificationValidation, messageIds: Set<MessageId>, startedAt: Int32) {
    guard let tag = storedTag(validation.kind) else { return }
    var state = notificationState(transaction)
    let entryKey = notificationKey(peerId: validation.peerId, threadId: validation.threadId, tag: tag)
    guard var entry = state.entries[entryKey], entry.revision == validation.revision else { return }
    if messageIds.isEmpty {
        // The server lists nothing unread here, so nothing it counts was dismissed on this device: the entry has
        // nothing left to hold back and is dropped. Kept, every scope ever read stayed in the state for good, and each
        // launch validated all of them again (one request each, the whole state rewritten after every one). A read made
        // here during the fetch raised the revision and returned above; what arrives after this is counted as new.
        state.entries.removeValue(forKey: entryKey)
        if validation.threadId == nil {
            // The reads recorded under the chat's threads the server keeps no list for go with it (`hasServerList`).
            state.entries = state.entries.filter { _, other in
                return other.peerId != entry.peerId || other.tag != tag || hasServerList(transaction: transaction, peerId: validation.peerId, threadId: other.threadId, kind: validation.kind)
            }
        }
    } else {
        entry.pending = false
        state.entries[entryKey] = entry
    }
    saveNotificationState(transaction, state)

    guard serverMessageCounterKinds(transaction: transaction, peerId: validation.peerId, threadId: validation.threadId).contains(validation.kind) else {
        return
    }
    let key = MessageCounterKey(peerId: validation.peerId, threadId: validation.threadId, kind: validation.kind)
    let isMember: (Message) -> Bool = { message in
        if let threadId = validation.threadId, message.threadId != threadId {
            return false
        }
        return messageCounterKinds(id: message.id, attributes: message.attributes, media: message.media).contains(validation.kind)
    }

    // The server may have cleared a newer notification on another device. Reconcile only
    // events older than this read-only fetch; an event arriving during it must remain visible.
    var members = Set<MessageId>()
    for id in transaction.getMessageCounterMembers(key, from: Int32.min, limit: 0) {
        let messageId = MessageId(peerId: validation.peerId, namespace: Namespaces.Message.Cloud, id: id)
        guard let message = transaction.getMessage(messageId), isMember(message) else { continue }
        if messageIds.contains(messageId) || notificationEventDate(message: message, kind: validation.kind) >= startedAt {
            members.insert(messageId)
            continue
        }
        transaction.updateMessage(messageId, update: { current in
            let attributes = current.attributes.map { attribute -> MessageAttribute in
                if validation.kind == .reaction, let reactions = attribute as? ReactionsMessageAttribute {
                    return reactions.withAllSeen()
                } else if validation.kind == .mention, attribute is ConsumablePersonalMentionMessageAttribute {
                    return ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                }
                return attribute
            }
            return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: current.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: current.author?.id, text: current.text, attributes: attributes, media: current.media))
        })
    }
    for messageId in messageIds where messageId.peerId == validation.peerId && messageId.namespace == Namespaces.Message.Cloud {
        if let message = transaction.getMessage(messageId), isMember(message) {
            members.insert(messageId)
        }
    }
    // The scope's exact count: the server's unread messages less the ones dismissed here (their stored copies are no
    // members), and those that arrived during the fetch.
    transaction.resetMessageCounter(key, holeUpperBound: 0, count: Int32(clamping: members.count), confirmed: true, answerMessageIds: members.map { $0.id })
}
