import Foundation
import UserNotifications

/// Retains APNs content on failure, or constructs a preview without private text/media when locked.
func patchgramNotificationFallback(_ original: UNNotificationContent, lockedMessage: String?) -> UNNotificationContent {
    guard let lockedMessage else {
        return original
    }
    // A fresh object cannot retain an attributed body or communication-intent enrichment.
    let content = UNMutableNotificationContent()
    content.body = lockedMessage
    content.badge = original.badge
    content.sound = original.sound
    content.userInfo = original.userInfo
    content.threadIdentifier = original.threadIdentifier
    content.categoryIdentifier = original.categoryIdentifier
    if #available(iOS 15.0, macOS 12.0, *) {
        content.interruptionLevel = original.interruptionLevel
        content.relevanceScore = original.relevanceScore
    }
    return content
}
