import Foundation

/// Stable action identities shared by settings and message menus; independent of translated labels.
public enum PatchgramContextMenuAction: String, CaseIterable {
    case viewInChat
    case addToFavorites
    case shareCallStats
    case rateCall
    case saveTelegramTone
    case saveAsNotificationSound
    case saveForSoundpad
    case increaseSpeed
    case sendGift
    case reply
    case sendNow
    case editTime
    case copyStickerId
    case downloadSticker
    case editHistory
    case shot
    case markReadUpToHere
    case copy
    case translate
    case speak
    case saveMedia
    case saveToFiles
    case sendLogs
    case messageReplies
    case edit
    case renameFile
    case editPrice
    case suggestPost
    case unvote
    case addTask
    case pin
    case stopPoll
    case copyLink
    case saveGif
    case editSticker
    case viewStickerSet
    case forward
    case hideForwardName
    case saveToCloud
    case patchgram = "patchgram"
    case selectFromUser
    case embed
    case report
    case restrict
    case statistics
    case pollStats
    case factCheck
    case viewInChannel
    case burn
    case delete
    case select

    public var canMove: Bool { return self != .patchgram && self != .delete }
    public var canHide: Bool { return ![Self.copy, .edit, .forward, .delete, .select].contains(self) }

    /// Ignore unknown/duplicate ids and keep the fixed actions in their original slots.
    public static func ordered(_ stored: [String]) -> [Self] {
        var seen = Set<Self>()
        var movable: [Self] = []
        for value in stored {
            if let action = Self(rawValue: value), action.canMove, seen.insert(action).inserted {
                movable.append(action)
            }
        }
        for action in allCases where action.canMove && seen.insert(action).inserted {
            movable.append(action)
        }
        var iterator = movable.makeIterator()
        return allCases.map { $0.canMove ? iterator.next()! : $0 }
    }

    public static func storedOrder(_ stored: [String]) -> [String] {
        let result = self.ordered(stored)
        return result == self.allCases ? [] : result.map(\.rawValue)
    }

    public static func hidden(_ stored: [String]) -> [String] {
        let requested = Set(stored)
        let legacy: Set<Self> = [.selectFromUser, .saveToCloud, .hideForwardName, .restrict, .report, .reply, .pin, .saveMedia, .messageReplies, .embed, .burn, .patchgram, .sendLogs, .copyStickerId, .editSticker, .viewStickerSet, .addToFavorites, .saveAsNotificationSound, .saveForSoundpad]
        return allCases.filter { $0.canHide && !legacy.contains($0) && requested.contains($0.rawValue) }.map(\.rawValue)
    }
}
