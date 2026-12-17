import Foundation
import UIKit
import SwiftUI
import Display

// The formatting buttons above the keyboard, ported from Swiftgram (`SGInputToolbar`).

public enum ChatFormattingToolbarAction: Hashable {
    case newLine
    case clearFormatting
    case quote
    case spoiler
    case bold
    case italic
    case date
    case monospace
    case link
    case underline
    case strikethrough
    case code

    fileprivate var systemImageName: String? {
        switch self {
        case .newLine: return "return"
        case .clearFormatting: return "pencil.slash"
        case .quote: return "text.quote"
        case .spoiler: return "eye.slash"
        case .bold: return "bold"
        case .italic: return "italic"
        case .date: return "calendar"
        case .monospace: return nil
        case .link: return "link"
        case .underline: return "underline"
        case .strikethrough: return "strikethrough"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

public struct ChatFormattingToolbarItem: Equatable, Identifiable {
    public let action: ChatFormattingToolbarAction
    public let title: String

    public var id: ChatFormattingToolbarAction {
        return self.action
    }

    public init(action: ChatFormattingToolbarAction, title: String) {
        self.action = action
        self.title = title
    }
}

private final class ChatFormattingToolbarModel: ObservableObject {
    @Published var items: [ChatFormattingToolbarItem] = []
    @Published var activeActions: Set<ChatFormattingToolbarAction> = []
    @Published var activeColor: UIColor = .systemBlue
    @Published var activeForegroundColor: UIColor = .white
    @Published var usesGlass: Bool = false
    var performAction: (ChatFormattingToolbarAction) -> Void = { _ in }
}

/// Draws the buttons and reports taps; the host decides where it stands and what an action does.
public final class ChatFormattingToolbarView: UIView {
    public static let height: CGFloat = 44.0

    private let model = ChatFormattingToolbarModel()
    private let host: UIHostingController<ChatFormattingToolbarContent>

    public init(action: @escaping (ChatFormattingToolbarAction) -> Void) {
        self.host = UIHostingController(rootView: ChatFormattingToolbarContent(model: self.model))
        self.host.view.backgroundColor = .clear
        if #available(iOS 16.4, *) {
            // The row stands right above the keyboard: SwiftUI must not move it out of the keyboard's way.
            self.host.safeAreaRegions = []
        }

        super.init(frame: CGRect())

        // A sideways drag scrolls the buttons; it must not navigate back.
        self.disablesInteractiveTransitionGestureRecognizer = true
        self.addSubview(self.host.view)

        self.model.performAction = action
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        self.host.view.frame = self.bounds
    }

    public func update(items: [ChatFormattingToolbarItem], activeColor: UIColor, activeForegroundColor: UIColor, isDark: Bool, usesGlass: Bool) {
        let style: UIUserInterfaceStyle = isDark ? .dark : .light
        if self.overrideUserInterfaceStyle != style {
            self.overrideUserInterfaceStyle = style
        }
        if self.model.items != items {
            self.model.items = items
        }
        if self.model.activeColor != activeColor {
            self.model.activeColor = activeColor
        }
        if self.model.activeForegroundColor != activeForegroundColor {
            self.model.activeForegroundColor = activeForegroundColor
        }
        if self.model.usesGlass != usesGlass {
            self.model.usesGlass = usesGlass
        }
    }

    /// The formats the text at the caret or in the selection has: their buttons are filled.
    public func updateActiveActions(_ activeActions: Set<ChatFormattingToolbarAction>) {
        if self.model.activeActions != activeActions {
            self.model.activeActions = activeActions
        }
    }
}

private struct ChatFormattingToolbarContent: View {
    @ObservedObject var model: ChatFormattingToolbarModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12.0) {
                ForEach(self.model.items) { item in
                    let isActive = self.model.activeActions.contains(item.action)
                    Button(action: {
                        self.model.performAction(item.action)
                    }) {
                        self.icon(item.action)
                            .foregroundColor(isActive ? Color(uiColor: self.model.activeForegroundColor) : .primary)
                    }
                    .buttonStyle(ChatFormattingToolbarButtonStyle(usesGlass: self.model.usesGlass, fillColor: isActive ? Color(uiColor: self.model.activeColor) : nil))
                    .animation(.easeInOut(duration: 0.2), value: isActive)
                    .accessibilityLabel(Text(item.title))
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                    // The two editing buttons stand apart from the formats.
                    .padding(.trailing, item.action == .clearFormatting ? 8.0 : 0.0)
                }
            }
            .modifier(ChatFormattingToolbarGlassContainer(usesGlass: self.model.usesGlass))
            .padding(.horizontal, 8.0)
            .padding(.vertical, 2.5)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func icon(_ action: ChatFormattingToolbarAction) -> some View {
        if let systemImageName = action.systemImageName {
            Image(systemName: systemImageName)
        } else {
            Text(verbatim: "M").font(.system(.body, design: .monospaced))
        }
    }
}

private struct ChatFormattingToolbarGlassContainer: ViewModifier {
    let usesGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), self.usesGlass {
            // The circles stay separate while sharing one glass rendering container.
            GlassEffectContainer(spacing: 0.0) {
                content
            }
        } else {
            content
        }
    }
}

private struct ChatFormattingToolbarBlurView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        return UIVisualEffectView(effect: UIBlurEffect(style: .extraLight))
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
    }
}

/// The circle under a button where there is no system glass.
private struct ChatFormattingToolbarFlatBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = self.colorScheme == .dark
        Group {
            if isDark {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().fill(Color.white.opacity(0.02)))
            } else {
                ChatFormattingToolbarBlurView()
                    .clipShape(Circle())
            }
        }
        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.0))
        .shadow(color: Color.black.opacity(isDark ? 0.12 : 0.04), radius: 6.0, x: 0.0, y: 3.0)
    }
}

private struct ChatFormattingToolbarButtonStyle: ButtonStyle {
    let usesGlass: Bool
    /// Set on the button of an active format.
    let fillColor: Color?

    private var size: CGFloat {
        return 39.0
    }

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *), self.usesGlass {
            configuration.label
                .frame(width: self.size, height: self.size)
                .contentShape(Circle())
                .glassEffect(.regular.tint(self.fillColor).interactive(), in: Circle())
        } else {
            configuration.label
                .frame(width: self.size, height: self.size)
                .contentShape(Circle())
                .background(Circle().fill(self.fillColor ?? .clear))
                .background(ChatFormattingToolbarFlatBackground())
                .overlay(Circle().fill(Color.black.opacity(configuration.isPressed ? 0.08 : 0.0)))
                .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
        }
    }
}
