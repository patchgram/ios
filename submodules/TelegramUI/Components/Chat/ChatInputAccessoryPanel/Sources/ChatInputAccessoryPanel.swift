import Foundation
import UIKit
import TelegramPresentationData
import TelegramUIPreferences
import GlassBackgroundComponent

public final class ChatInputAccessoryPanelEnvironment: Equatable {
    public let theme: PresentationTheme
    public let strings: PresentationStrings
    public let nameDisplayOrder: PresentationPersonNameOrder
    public let dateTimeFormat: PresentationDateTimeFormat
    
    public init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        nameDisplayOrder: PresentationPersonNameOrder,
        dateTimeFormat: PresentationDateTimeFormat
    ) {
        self.theme = theme
        self.strings = strings
        self.nameDisplayOrder = nameDisplayOrder
        self.dateTimeFormat = dateTimeFormat
    }

    public static func ==(lhs: ChatInputAccessoryPanelEnvironment, rhs: ChatInputAccessoryPanelEnvironment) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.nameDisplayOrder != rhs.nameDisplayOrder {
            return false
        }
        if lhs.dateTimeFormat != rhs.dateTimeFormat {
            return false
        }
        return true
    }
}

public final class ChatInputAccessoryPanelTransitionData {
    public let titleView: UIView
    public let textView: UIView
    public let lineView: UIView
    public let imageView: UIView?
    
    public init(titleView: UIView, textView: UIView, lineView: UIView, imageView: UIView?) {
        self.titleView = titleView
        self.textView = textView
        self.lineView = lineView
        self.imageView = imageView
    }
}

public protocol ChatInputAccessoryPanelView: UIView {
    var contentTintView: UIView { get }
    var storedFrameBeforeDismissed: CGRect? { get set }
    var transitionData: ChatInputAccessoryPanelTransitionData? { get }
}

/// What the send animation needs from whichever accessory panel is on screen: the four views it
/// flies into the bubble, the view they are positioned in, and where the panel was.
///
/// The animation used to be typed against `ChatInputAccessoryPanelView` directly. Old Design does
/// not have one — it draws Telegram 12.0's `ReplyAccessoryPanelNode` above the input bar instead —
/// and rather than give that design a second animation path, the payload is narrowed to the four
/// things the animation actually reads, which both panels can supply.
public final class ChatInputAccessoryPanelTransitionSource {
    public let data: ChatInputAccessoryPanelTransitionData
    public let parentView: UIView
    public let frame: CGRect
    /// Set only by the glass panel, and in **window** coordinates — the animation converts it with
    /// `from: nil`. The 12.0 panel keeps its pre-dismissal frame in its parent's space instead and
    /// passes it as `frame`, so it leaves this nil.
    public let storedFrameBeforeDismissed: CGRect?

    public init(data: ChatInputAccessoryPanelTransitionData, parentView: UIView, frame: CGRect, storedFrameBeforeDismissed: CGRect?) {
        self.data = data
        self.parentView = parentView
        self.frame = frame
        self.storedFrameBeforeDismissed = storedFrameBeforeDismissed
    }
}

public extension ChatInputAccessoryPanelView {
    var transitionSource: ChatInputAccessoryPanelTransitionSource? {
        guard let data = self.transitionData, let parentView = self.superview else {
            return nil
        }
        return ChatInputAccessoryPanelTransitionSource(
            data: data,
            parentView: parentView,
            frame: self.frame,
            storedFrameBeforeDismissed: self.storedFrameBeforeDismissed
        )
    }
}
