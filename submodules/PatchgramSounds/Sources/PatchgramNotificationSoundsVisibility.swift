import Foundation

/// Patchgram: whether the notification-sounds feature shows itself at all.
///
/// The machinery behind it stays wired up either way — per-chat pickers, the notification-service
/// override, the catalog sync — this only decides whether the user is offered a way in. Two places
/// read it: the settings entry that opens the sounds screen, and the message context menu's "save
/// as notification sound". They are meant to appear and disappear together; before this they were
/// hidden by commenting one of them out, which is how the menu item outlived its own screen.
public let patchgramNotificationSoundsVisible = false
