import Foundation

/// The icon a tab of the tab bar shows (Patchgram → Appearance → Tabs).
/// The raw values are stored and shared in settings profiles: never renumber them.
public enum PatchgramTabIconStyle: Int32, Codable, CaseIterable {
    case standard = 0
    /// Telegram's New Year icons (from its 13.6 release, which showed them between 24 December 2026 and 1 January 2027).
    case holiday = 1
}

public enum PatchgramTab: CaseIterable {
    case contacts
    case calls
    case news
    case chats
    case settings

    private var resourceName: String {
        switch self {
        case .contacts:
            return "Contacts"
        case .calls:
            return "Calls"
        case .news:
            return "News"
        case .chats:
            return "Chats"
        case .settings:
            return "Settings"
        }
    }

    /// The still icon, shown under Reduce Motion and while the tab is not drawn by its animation.
    public func imageName(style: PatchgramTabIconStyle) -> String {
        switch style {
        case .standard:
            return "Chat List/Tabs/Icon\(self.resourceName)"
        case .holiday:
            return "Chat List/Tabs/Holiday/Icon\(self.resourceName)"
        }
    }

    /// The animation the tab plays when it is selected.
    public func animationName(style: PatchgramTabIconStyle) -> String {
        switch style {
        case .standard:
            return "Tab\(self.resourceName)"
        case .holiday:
            return "Tab\(self.resourceName)Holiday"
        }
    }
}

/// The icon picked for every tab.
public struct PatchgramTabIcons: Equatable {
    public var contacts: PatchgramTabIconStyle
    public var calls: PatchgramTabIconStyle
    public var news: PatchgramTabIconStyle
    public var chats: PatchgramTabIconStyle
    public var settings: PatchgramTabIconStyle

    public init(contacts: PatchgramTabIconStyle = .standard, calls: PatchgramTabIconStyle = .standard, news: PatchgramTabIconStyle = .standard, chats: PatchgramTabIconStyle = .standard, settings: PatchgramTabIconStyle = .standard) {
        self.contacts = contacts
        self.calls = calls
        self.news = news
        self.chats = chats
        self.settings = settings
    }

    public subscript(tab: PatchgramTab) -> PatchgramTabIconStyle {
        get {
            switch tab {
            case .contacts:
                return self.contacts
            case .calls:
                return self.calls
            case .news:
                return self.news
            case .chats:
                return self.chats
            case .settings:
                return self.settings
            }
        }
        set {
            switch tab {
            case .contacts:
                self.contacts = newValue
            case .calls:
                self.calls = newValue
            case .news:
                self.news = newValue
            case .chats:
                self.chats = newValue
            case .settings:
                self.settings = newValue
            }
        }
    }
}
