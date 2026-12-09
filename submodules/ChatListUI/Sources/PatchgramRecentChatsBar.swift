import UIKit
import AccountContext
import AvatarNode
import Display
import ComponentFlow
import ContextUI
import EmojiStatusComponent
import PatchgramDesignCore
import GlassBackgroundComponent
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences

extension PatchgramRecentMessagePosition {
    init(_ message: EngineMessage) {
        self.init(timestamp: message.timestamp, namespace: message.id.namespace, id: message.id.id)
    }
}

public struct PatchgramRecentChatAvatar: Equatable {
    public let id: String
    public let peer: EnginePeer?
    public let threadId: Int64?
    public let title: String
    public let topicIconFileId: Int64?
    public let topicIconColor: Int32?
    public let color: UIColor
    public let unreadCount: Int32
    public let markedUnread: Bool
    public let mentions: Bool
    public let reactions: Bool
    public let onlineUntil: Int32
    public let videoChat: Bool
    public let muted: Bool
    var latestMessagePosition: PatchgramRecentMessagePosition?

    public init(id: String, peer: EnginePeer? = nil, threadId: Int64? = nil, title: String, topicIconFileId: Int64? = nil, topicIconColor: Int32? = nil, color: UIColor = .systemBlue, unreadCount: Int32 = 0, markedUnread: Bool = false, mentions: Bool = false, reactions: Bool = false, onlineUntil: Int32 = 0, videoChat: Bool = false, muted: Bool = false) {
        self.id = id
        self.peer = peer
        self.threadId = threadId
        self.title = title
        self.topicIconFileId = topicIconFileId
        self.topicIconColor = topicIconColor
        self.color = color
        self.unreadCount = unreadCount
        self.markedUnread = markedUnread
        self.mentions = mentions
        self.reactions = reactions
        self.onlineUntil = onlineUntil
        self.videoChat = videoChat
        self.muted = muted
        self.latestMessagePosition = nil
    }

    public init?(item: EngineChatList.Item) {
        guard let peer = item.renderedPeer.peer else { return nil }
        let title: String
        let threadId: Int64?
        if case let .forum(id) = item.id { threadId = id } else { threadId = nil }
        if let data = item.threadData {
            title = data.info.title
        } else {
            switch peer {
            case let .user(user): title = [user.firstName, user.lastName].compactMap { $0 }.joined(separator: " ")
            case let .legacyGroup(group): title = group.title
            case let .channel(channel): title = channel.title
            case let .secretChat(chat):
                if case let .user(user) = item.renderedPeer.peers[chat.regularPeerId] {
                    title = [user.firstName, user.lastName].compactMap { $0 }.joined(separator: " ")
                } else { title = "Chat" }
            case let .community(community): title = community.title
            }
        }
        var until: Int32 = 0
        if case let .present(value) = item.presence?.status { until = value }
        let videoChat: Bool
        switch peer {
        case let .legacyGroup(group): videoChat = group.flags.contains(.hasActiveVoiceChat)
        case let .channel(channel): videoChat = channel.flags.contains(.hasActiveVoiceChat)
        default: videoChat = false
        }
        self.init(id: "\(peer.id.toInt64()):\(threadId ?? 0)", peer: peer, threadId: threadId, title: title, topicIconFileId: item.threadData?.info.icon, topicIconColor: item.threadData?.info.iconColor, color: item.threadData.map { UIColor(rgb: UInt32(bitPattern: $0.info.iconColor)) } ?? .systemBlue, unreadCount: item.threadData?.incomingUnreadCount ?? item.readCounters?.count ?? 0, markedUnread: item.threadData?.isMarkedUnread ?? item.readCounters?.markedUnread ?? false, mentions: item.hasUnseenMentions, reactions: item.hasUnseenReactions, onlineUntil: until, videoChat: videoChat, muted: item.isMuted)
        self.latestMessagePosition = item.messages.max(by: { $0.index < $1.index }).map(PatchgramRecentMessagePosition.init)
    }
}

private final class RecentChatMenuSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .center
    private let view: UIView
    private let above: Bool

    init(view: UIView, above: Bool) {
        self.view = view
        self.above = above
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.view, contentAreaInScreenSpace: mainWindowScreenBounds, actionsPosition: self.above ? .top : .bottom)
    }
}

private final class RecentChatAvatarButton: UIControl {
    private let contentView = UIView()
    private weak var context: AccountContext?
    private var menuAbove = false
    private lazy var legacyLongPress = UILongPressGestureRecognizer(target: self, action: #selector(self.legacyMenuPressed(_:)))

    override var isHighlighted: Bool {
        didSet {
            guard self.isHighlighted != oldValue else { return }
            let scale: CGFloat = self.isHighlighted ? 0.9 : 1.0
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.0 : (self.isHighlighted ? 0.12 : 0.25), delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut], animations: {
                self.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
            })
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let tracking = super.beginTracking(touch, with: event)
        self.isHighlighted = tracking
        return tracking
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        self.isHighlighted = self.bounds.contains(touch.location(in: self))
        return super.continueTracking(touch, with: event)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        self.isHighlighted = false
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        self.isHighlighted = false
        super.cancelTracking(with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.contentView.bounds = self.bounds
        self.contentView.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
    }

    let avatar = AvatarNode(font: Font.regular(20.0))
    let topic = UILabel()
    let topicIcon = ComponentView<Empty>()
    let unread = UILabel()
    let activity = UILabel()
    let online = UIView()
    let video = UIImageView(image: UIImage(systemName: "video.fill"))
    var item: PatchgramRecentChatAvatar?
    var action: ((PatchgramRecentChatAvatar) -> Void)?
    var removeAction: ((PatchgramRecentChatAvatar) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.contentView)
        self.contentView.isUserInteractionEnabled = false
        self.contentView.addSubview(self.avatar.view)
        self.avatar.view.isUserInteractionEnabled = false
        for label in [self.topic, self.unread, self.activity] {
            label.textAlignment = .center
            label.clipsToBounds = true
            self.contentView.addSubview(label)
        }
        self.topic.font = Font.semibold(21.0)
        self.topic.layer.cornerRadius = 24.0
        self.unread.font = Font.semibold(11.0)
        self.activity.font = Font.semibold(10.0)
        self.contentView.addSubview(self.online)
        self.contentView.addSubview(self.video)
        self.video.contentMode = .center
        self.video.clipsToBounds = true
        self.video.layer.cornerRadius = 9.0
        self.online.layer.cornerRadius = 5.5
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.addGestureRecognizer(self.legacyLongPress)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func pressed() { if let item = self.item { self.action?(item) } }

    @objc private func legacyMenuPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let context = self.context, let item = self.item, self.removeAction != nil else { return }
        self.isHighlighted = false
        let items: [ContextMenuItem] = [.action(ContextMenuActionItem(text: patchgramLocalized("Remove from Recent"), icon: { theme in
            return generateTintedImage(image: UIImage(systemName: "eye.slash"), color: theme.contextMenu.primaryColor)
        }, iconPosition: .left, action: { [weak self] _, dismiss in
            dismiss(.default)
            self?.removeAction?(item)
        }))]
        let controller = makeContextController(context: context, presentationData: context.sharedContext.currentPresentationData.with { $0 }, source: .reference(RecentChatMenuSource(view: self, above: self.menuAbove)), items: .single(ContextController.Items(content: .list(items))))
        context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = self.item, self.removeAction != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil, actionProvider: { [weak self] _ in
            let remove = UIAction(title: patchgramLocalized("Remove from Recent"), image: UIImage(systemName: "eye.slash")) { _ in
                self?.removeAction?(item)
            }
            return UIMenu(children: [remove])
        })
    }

    /// Lays a badge out by bounds and centre, so a badge scaled down while hidden keeps its place.
    private func place(_ view: UIView, frame: CGRect) {
        view.bounds = CGRect(origin: CGPoint(), size: frame.size)
        view.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Shows or hides a badge. Animated (a badge switch flipped in Appearance), it grows in and shrinks out like
    /// the tab and folder badges; otherwise it changes at once.
    private func setBadgeVisible(_ view: UIView, _ visible: Bool, animated: Bool) {
        let wasVisible = !view.isHidden && view.alpha > 0.0
        view.isHidden = false
        let hiddenTransform = CGAffineTransform(scaleX: 0.001, y: 0.001)
        guard wasVisible != visible else {
            return
        }
        if animated {
            if visible {
                view.alpha = 0.0
                view.transform = hiddenTransform
            }
            // Shrinking out is critically damped: an overshoot past zero scale would flip the badge.
            UIView.animate(withDuration: visible ? 0.4 : 0.25, delay: 0.0, usingSpringWithDamping: visible ? 0.78 : 1.0, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                view.alpha = visible ? 1.0 : 0.0
                view.transform = visible ? .identity : hiddenTransform
            })
        } else {
            view.alpha = visible ? 1.0 : 0.0
            view.transform = visible ? .identity : hiddenTransform
        }
    }

    func update(context: AccountContext, theme: PresentationTheme, item: PatchgramRecentChatAvatar, settings: PatchgramRecentChatsSettings, legacy: Bool, animateBadges: Bool) {
        self.context = context
        self.menuAbove = settings.atBottom
        self.legacyLongPress.isEnabled = legacy && self.removeAction != nil
        self.isContextMenuInteractionEnabled = !legacy && self.removeAction != nil
        self.item = item
        self.accessibilityLabel = item.title
        let avatarFrame = CGRect(x: 7.0, y: 10.0, width: 48.0, height: 48.0)
        self.avatar.frame = avatarFrame
        self.topic.frame = avatarFrame
        self.topic.isHidden = item.peer != nil && item.threadId == nil
        self.avatar.isHidden = !self.topic.isHidden
        if self.topic.isHidden {
            // Use the standard renderer: it also draws initials for peers without a photo.
            self.avatar.setPeer(context: context, theme: theme, peer: item.peer, displayDimensions: avatarFrame.size)
        } else {
            self.topic.text = String(item.title.prefix(1)).uppercased()
            self.topic.textColor = .white
            self.topic.backgroundColor = item.color
        }
        if let threadId = item.threadId {
            self.topic.isHidden = true
            self.avatar.isHidden = true
            let content: EmojiStatusComponent.Content
            if threadId == 1 {
                content = .image(image: UIImage(systemName: "number.circle.fill"), tintColor: theme.list.itemAccentColor)
            } else if let icon = item.topicIconFileId, icon != 0 {
                content = .animation(content: .customEmoji(fileId: icon), size: avatarFrame.size, placeholderColor: theme.list.mediaPlaceholderColor, themeColor: theme.list.itemAccentColor, loopMode: .count(0))
            } else {
                content = .topic(title: String(item.title.prefix(1)), color: item.topicIconColor ?? 0x6FB9F0, size: avatarFrame.size)
            }
            let _ = self.topicIcon.update(transition: .immediate, component: AnyComponent(EmojiStatusComponent(context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer, content: content, isVisibleForAnimations: false, action: nil)), environment: {}, containerSize: avatarFrame.size)
            if let view = self.topicIcon.view {
                if view.superview == nil { self.contentView.insertSubview(view, belowSubview: self.unread) }
                view.frame = avatarFrame
                view.isUserInteractionEnabled = false
            }
        } else {
            self.topicIcon.view?.removeFromSuperview()
        }
        self.setBadgeVisible(self.unread, settings.includesBadge(0) && (item.unreadCount != 0 || item.markedUnread), animated: animateBadges)
        self.unread.text = item.unreadCount > 99 ? "99+" : (item.unreadCount > 0 ? "\(item.unreadCount)" : "•")
        self.unread.textColor = .white
        self.unread.backgroundColor = item.muted ? theme.list.itemSecondaryTextColor : theme.list.itemAccentColor
        let width = max(19.0, self.unread.intrinsicContentSize.width + 8.0)
        self.place(self.unread, frame: CGRect(x: 59.0 - width, y: 43.0, width: width, height: 19.0))
        self.unread.layer.cornerRadius = 9.5
        var indicators: [String] = []
        if settings.includesBadge(1) && item.mentions { indicators.append("@") }
        if settings.includesBadge(2) && item.reactions { indicators.append("♥") }
        self.setBadgeVisible(self.video, settings.includesBadge(4) && item.videoChat, animated: animateBadges)
        self.place(self.video, frame: CGRect(x: 5.0, y: 44.0, width: 18.0, height: 18.0))
        self.video.image = UIImage(systemName: "video.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold))
        self.video.tintColor = .white
        self.video.backgroundColor = theme.list.itemAccentColor
        self.activity.text = indicators.joined(separator: " ")
        self.setBadgeVisible(self.activity, !indicators.isEmpty, animated: animateBadges)
        self.activity.textColor = .white
        self.activity.backgroundColor = theme.list.itemAccentColor
        let activityWidth = max(17.0, self.activity.intrinsicContentSize.width + 7.0)
        self.place(self.activity, frame: CGRect(x: 59.0 - activityWidth, y: 6.0, width: activityWidth, height: 17.0))
        self.activity.layer.cornerRadius = 8.5
        self.place(self.online, frame: CGRect(x: 7.0, y: 8.0, width: 11.0, height: 11.0))
        self.online.backgroundColor = .systemGreen
        self.online.layer.borderColor = theme.chatList.backgroundColor.cgColor
        self.online.layer.borderWidth = 1.5
        self.setBadgeVisible(self.online, settings.includesBadge(3) && item.onlineUntil > Int32(Date().timeIntervalSince1970), animated: animateBadges)
    }
}

/// The same strip is used in the chat list and its Appearance preview.
public final class PatchgramRecentChatsBar: UIView {
    public static let height: CGFloat = 72.0
    private let glass = GlassBackgroundView()
    private let legacyBackground = NavigationBackgroundNode(color: .clear)
    private let previewShade = UIView()
    private let separator = UIView()
    private let scrollView = UIScrollView()
    private var buttons: [String: RecentChatAvatarButton] = [:]
    private var order: [String] = []
    private var currentSettings: PatchgramRecentChatsSettings?
    public var openChat: ((PatchgramRecentChatAvatar) -> Void)?
    var removeChat: ((PatchgramRecentChatAvatar) -> Void)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.legacyBackground.view)
        self.legacyBackground.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        self.previewShade.backgroundColor = UIColor(white: 0.0, alpha: 0.045)
        self.previewShade.isUserInteractionEnabled = false
        self.addSubview(self.previewShade)
        self.addSubview(self.separator)
        self.addSubview(self.scrollView)
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceHorizontal = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(context: AccountContext, theme: PresentationTheme, items: [PatchgramRecentChatAvatar], settings: PatchgramRecentChatsSettings, legacy: Bool, size: CGSize, animated: Bool, preview: Bool = false, embedded: Bool = false) {
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        // A settings change (a switch flipped in Appearance) animates the way the tab and folder previews do:
        // badges and chats grow in and shrink out. Chats coming and going on their own keep the plain fade.
        let settingsChanged = animated && self.currentSettings != nil && self.currentSettings != settings
        self.currentSettings = settings
        let barAlpha: CGFloat = preview && !settings.enabled ? 0.4 : 1.0
        if settingsChanged && self.alpha != barAlpha {
            UIView.animate(withDuration: 0.25, delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.alpha = barAlpha
            })
        } else {
            self.alpha = barAlpha
        }
        self.layer.cornerRadius = legacy || embedded ? 0.0 : 22.0
        self.backgroundColor = .clear
        self.legacyBackground.isHidden = !legacy || embedded
        self.legacyBackground.frame = CGRect(origin: .zero, size: size)
        self.legacyBackground.updateColor(color: theme.rootController.navigationBar.blurredBackgroundColor, transition: .immediate)
        self.legacyBackground.update(size: size, transition: .immediate)
        self.glass.isHidden = legacy || embedded
        self.glass.frame = CGRect(origin: .zero, size: size)
        self.glass.update(size: size, cornerRadius: 22.0, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: false, transition: .immediate)
        self.previewShade.frame = CGRect(origin: .zero, size: size)
        self.previewShade.layer.cornerRadius = legacy || embedded ? 0.0 : 22.0
        self.previewShade.isHidden = !preview || legacy || theme.overallDarkAppearance
        self.separator.backgroundColor = legacy ? theme.rootController.navigationBar.separatorColor : theme.list.itemBlocksSeparatorColor
        self.separator.frame = CGRect(x: 0.0, y: size.height - UIScreenPixel, width: size.width, height: UIScreenPixel)
        self.separator.isHidden = !legacy && !embedded
        self.scrollView.frame = CGRect(origin: .zero, size: size)
        let itemWidth: CGFloat = 62.0
        let previousOffset = self.scrollView.contentOffset.x
        let anchorIndex = min(max(0, Int(previousOffset / itemWidth)), max(0, self.order.count - 1))
        let anchor = self.order.isEmpty ? nil : self.order[anchorIndex]
        let newOrder = items.map(\.id)
        let validIds = Set(newOrder)
        for id in self.order where !validIds.contains(id) {
            if let button = self.buttons.removeValue(forKey: id) {
                if animated {
                    UIView.animate(withDuration: 0.2, animations: {
                        button.alpha = 0.0
                        if settingsChanged {
                            button.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                        }
                    }, completion: { _ in button.removeFromSuperview() })
                } else { button.removeFromSuperview() }
            }
        }
        for (index, item) in items.enumerated() {
            let button: RecentChatAvatarButton
            let isNew = self.buttons[item.id] == nil
            if let current = self.buttons[item.id] { button = current } else {
                button = RecentChatAvatarButton(frame: .zero)
                self.buttons[item.id] = button
                self.scrollView.addSubview(button)
                button.action = { [weak self] item in self?.openChat?(item) }
            }
            button.removeAction = self.removeChat
            button.update(context: context, theme: theme, item: item, settings: settings, legacy: legacy, animateBadges: settingsChanged && !isNew)
            let frame = CGRect(x: 4.0 + CGFloat(index) * itemWidth, y: 0.0, width: itemWidth, height: size.height)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let bounds = CGRect(origin: CGPoint(), size: frame.size)
            if isNew {
                button.bounds = bounds
                button.center = center
                button.alpha = animated ? 0.0 : 1.0
                if settingsChanged {
                    button.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                }
            }
            if animated {
                let animations = {
                    button.bounds = bounds
                    button.center = center
                    button.alpha = 1.0
                    button.transform = .identity
                }
                if settingsChanged {
                    UIView.animate(withDuration: 0.4, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: animations)
                } else {
                    UIView.animate(withDuration: 0.3, delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: animations)
                }
            } else {
                button.transform = .identity
                button.bounds = bounds
                button.center = center
                button.alpha = 1.0
            }
        }
        self.scrollView.contentSize = CGSize(width: CGFloat(items.count) * itemWidth + 8.0, height: size.height)
        var offset = previousOffset
        if previousOffset > 1.0, !self.scrollView.isTracking, !self.scrollView.isDecelerating, let anchor, let index = newOrder.firstIndex(of: anchor) {
            offset += CGFloat(index - anchorIndex) * itemWidth
        }
        self.scrollView.contentOffset.x = min(max(0.0, offset), max(0.0, self.scrollView.contentSize.width - size.width))
        self.order = newOrder
    }
}

final class PatchgramRecentChatsPanelComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let items: [PatchgramRecentChatAvatar]
    let settings: PatchgramRecentChatsSettings
    let openChat: (PatchgramRecentChatAvatar) -> Void
    let removeChat: (PatchgramRecentChatAvatar) -> Void

    init(context: AccountContext, theme: PresentationTheme, items: [PatchgramRecentChatAvatar], settings: PatchgramRecentChatsSettings, openChat: @escaping (PatchgramRecentChatAvatar) -> Void, removeChat: @escaping (PatchgramRecentChatAvatar) -> Void) {
        self.context = context
        self.theme = theme
        self.items = items
        self.settings = settings
        self.openChat = openChat
        self.removeChat = removeChat
    }

    static func ==(lhs: PatchgramRecentChatsPanelComponent, rhs: PatchgramRecentChatsPanelComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.items == rhs.items && lhs.settings == rhs.settings
    }

    func makeView() -> PatchgramRecentChatsBar { return PatchgramRecentChatsBar(frame: .zero) }

    func update(view: PatchgramRecentChatsBar, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        let size = CGSize(width: availableSize.width, height: PatchgramRecentChatsBar.height)
        view.openChat = self.openChat
        view.removeChat = self.removeChat
        view.update(context: self.context, theme: self.theme, items: self.items, settings: self.settings, legacy: PatchgramDesign.isLegacyDesignEnabled, size: size, animated: !view.bounds.isEmpty, embedded: true)
        return size
    }
}
