import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TextFormat
import AccountContext
import ChatPresentationInterfaceState
import ChatInputTextNode
import ChatFormattingToolbar
import PatchgramDesignCore

/// The formats the next typed text gets, chosen with nothing selected and no word at the caret. It follows the caret
/// while text is typed there and ends when the caret goes elsewhere.
struct ChatFormattingToolbarTyping: Equatable {
    var actions: Set<ChatFormattingToolbarAction>
    private(set) var location: Int
    private(set) var textLength: Int

    init(actions: Set<ChatFormattingToolbarAction>, location: Int, textLength: Int) {
        self.actions = actions
        self.location = location
        self.textLength = textLength
    }

    /// Moves along with an edit made at the caret and returns the range it inserted; nil when the caret moved otherwise.
    mutating func advance(selection: NSRange, textLength: Int) -> NSRange? {
        let delta = selection.location - self.location
        guard selection.length == 0, textLength - self.textLength == delta else {
            return nil
        }
        let inserted = NSRange(location: min(self.location, selection.location), length: max(0, delta))
        self.location = selection.location
        self.textLength = textLength
        return inserted
    }
}

private let formattingToolbarInlineAttributes: [(attribute: NSAttributedString.Key, action: ChatFormattingToolbarAction)] = [
    (ChatTextInputAttributes.bold, .bold),
    (ChatTextInputAttributes.italic, .italic),
    (ChatTextInputAttributes.monospace, .monospace),
    (ChatTextInputAttributes.strikethrough, .strikethrough),
    (ChatTextInputAttributes.underline, .underline),
    (ChatTextInputAttributes.spoiler, .spoiler)
]

// Patchgram "Formatting Toolbar": Swiftgram's row of formatting buttons between the input field and the keyboard.
extension ChatTextInputPanelNode {
    private var formattingToolbarSpacing: CGFloat {
        // Old Design's panel already ends with a margin under the field.
        return PatchgramDesign.isLegacyDesignEnabled ? 0.0 : 6.0
    }

    /// The row stands above the system keyboard only. The emoji panel grows over the input panel by the panel's
    /// minimal height, which does not count the row.
    private func displaysFormattingToolbar(interfaceState: ChatPresentationInterfaceState) -> Bool {
        guard self.supportsFormattingToolbar, PatchgramRuntime.formattingToolbar, self.isFocused else {
            return false
        }
        if case .text = interfaceState.inputMode {
            return true
        }
        return false
    }

    /// What the row adds to the panel's height.
    func formattingToolbarHeight(interfaceState: ChatPresentationInterfaceState) -> CGFloat {
        return self.displaysFormattingToolbar(interfaceState: interfaceState) ? self.formattingToolbarSpacing + ChatFormattingToolbarView.height : 0.0
    }

    /// Lays the row out under a panel of `panelHeight` and returns the height it adds.
    func updateFormattingToolbar(panelHeight: CGFloat, width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, interfaceState: ChatPresentationInterfaceState, transition: ContainedViewLayoutTransition) -> CGFloat {
        guard self.displaysFormattingToolbar(interfaceState: interfaceState) else {
            if let formattingToolbarView = self.formattingToolbarView {
                self.formattingToolbarView = nil
                self.setFormattingToolbarTyping(nil)
                formattingToolbarView.isUserInteractionEnabled = false
                transition.updateAlpha(layer: formattingToolbarView.layer, alpha: 0.0, completion: { [weak formattingToolbarView] _ in
                    formattingToolbarView?.removeFromSuperview()
                })
            }
            return 0.0
        }

        let frame = CGRect(origin: CGPoint(x: leftInset, y: panelHeight + self.formattingToolbarSpacing), size: CGSize(width: max(1.0, width - leftInset - rightInset), height: ChatFormattingToolbarView.height))
        let formattingToolbarView: ChatFormattingToolbarView
        if let current = self.formattingToolbarView {
            formattingToolbarView = current
            transition.updateFrame(view: formattingToolbarView, frame: frame)
        } else {
            formattingToolbarView = ChatFormattingToolbarView(action: { [weak self] action in
                self?.performFormattingToolbarAction(action)
            })
            formattingToolbarView.frame = frame
            formattingToolbarView.alpha = 0.0
            self.formattingToolbarView = formattingToolbarView
            self.view.addSubview(formattingToolbarView)
        }
        formattingToolbarView.update(
            items: self.formattingToolbarItems(interfaceState: interfaceState),
            activeColor: interfaceState.theme.list.itemCheckColors.fillColor,
            activeForegroundColor: interfaceState.theme.list.itemCheckColors.foregroundColor,
            isDark: interfaceState.theme.overallDarkAppearance,
            usesGlass: !PatchgramDesign.isLegacyDesignEnabled
        )
        self.updateFormattingToolbarActiveActions()
        // A recording keeps the row's place, so that the panel does not move under the finger holding the button.
        let isRecording = interfaceState.inputTextPanelState.mediaRecordingState != nil
        formattingToolbarView.isUserInteractionEnabled = !isRecording
        transition.updateAlpha(layer: formattingToolbarView.layer, alpha: isRecording ? 0.0 : 1.0)
        return self.formattingToolbarSpacing + ChatFormattingToolbarView.height
    }

    /// Fills the buttons of the formats the text has at the caret or in the selection. Runs on every text and selection
    /// change, so it reads nothing while the row is hidden.
    func updateFormattingToolbarActiveActions() {
        guard let formattingToolbarView = self.formattingToolbarView else {
            return
        }
        var activeActions: Set<ChatFormattingToolbarAction> = []
        if let richTextInputNode = self.richTextInputNode {
            if richTextInputNode.usesNativeRichTextEngine {
                // Its state already counts the formats chosen for the next typed text.
                activeActions = self.nativeFormattingToolbarActiveActions(richTextInputNode)
                if richTextInputNode.currentRichTextLinkURL() != nil {
                    activeActions.insert(.link)
                }
            } else {
                let text = richTextInputNode.attributedText ?? NSAttributedString()
                let selection = richTextInputNode.selectedRange
                activeActions = chatFormattingToolbarActiveActions(text: text, selection: selection)
                if let typing = self.formattingToolbarTyping {
                    if chatFormattingToolbarCaretIsOnEmptyLine(text: text.string, selection: selection) {
                        activeActions = typing.actions
                    } else {
                        activeActions = activeActions.intersection([.quote, .code]).union(typing.actions)
                    }
                }
            }
        }
        formattingToolbarView.updateActiveActions(activeActions)
    }

    private func nativeFormattingToolbarActiveActions(_ richTextInputNode: ChatRichTextInputNode) -> Set<ChatFormattingToolbarAction> {
        return Set(richTextInputNode.activeFormatActions().compactMap { action -> ChatFormattingToolbarAction? in
            switch action {
            case .bold: return .bold
            case .italic: return .italic
            case .monospace: return .monospace
            case .strikethrough: return .strikethrough
            case .underline: return .underline
            case .spoiler: return .spoiler
            case .quote: return .quote
            case .code: return .code
            case .pullQuote, .date, .clearFormatting, .clearSelectedFormatting: return nil
            }
        })
    }

    // MARK: Formats for the next typed text

    private func setFormattingToolbarTyping(_ typing: ChatFormattingToolbarTyping?) {
        if self.formattingToolbarTyping == nil && typing == nil {
            return
        }
        self.formattingToolbarTyping = typing
        guard let richTextInputNode = self.richTextInputNode else {
            return
        }
        // A spoiler is covered unless the selection is in it, and a caret at its end is not: without this the text would
        // disappear as it is typed.
        richTextInputNode.keepsSpoilersRevealed = typing?.actions.contains(.spoiler) ?? false
        richTextInputNode.setTypingFormats(typing.map { typing -> Set<ChatRichTextFormatAction> in
            return Set(typing.actions.compactMap { action -> ChatRichTextFormatAction? in
                switch action {
                case .bold: return .bold
                case .italic: return .italic
                case .monospace: return .monospace
                case .strikethrough: return .strikethrough
                case .underline: return .underline
                case .spoiler: return .spoiler
                case .quote, .code, .link, .date, .newLine, .clearFormatting: return nil
                }
            })
        })
    }

    /// The user edited the text. In the legacy field the text typed at the caret gets exactly the chosen formats here,
    /// before the field is decorated; the native editor types with them itself.
    func formattingToolbarUserEditedText() {
        guard var typing = self.formattingToolbarTyping, let richTextInputNode = self.richTextInputNode else {
            return
        }
        guard let inserted = typing.advance(selection: richTextInputNode.selectedRange, textLength: richTextInputNode.attributedText?.length ?? 0) else {
            self.setFormattingToolbarTyping(nil)
            return
        }
        if inserted.length != 0, let textStorage = (richTextInputNode.inputView as? ChatInputTextView)?.textStorage, NSMaxRange(inserted) <= textStorage.length {
            textStorage.beginEditing()
            for (attribute, action) in formattingToolbarInlineAttributes {
                if typing.actions.contains(action) {
                    textStorage.addAttribute(attribute, value: true as Bool, range: inserted)
                } else {
                    textStorage.removeAttribute(attribute, range: inserted)
                }
            }
            if typing.actions.contains(.quote) {
                textStorage.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: false), range: inserted)
            } else if typing.actions.contains(.code) {
                textStorage.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .code(language: nil), isCollapsed: false), range: inserted)
            }
            textStorage.endEditing()
            // The block now holds the line, and what is typed on keeps to it.
            typing.actions.subtract([.quote, .code])
        }
        self.setFormattingToolbarTyping(typing)
    }

    /// The chat set the text or the selection (its echo of the user's edit comes here too), or the caret moved.
    func formattingToolbarStateDidChange() {
        if var typing = self.formattingToolbarTyping, let richTextInputNode = self.richTextInputNode {
            let textLength = richTextInputNode.attributedText?.length ?? 0
            // Emptied by the chat: the message was sent.
            let isCleared = textLength == 0 && typing.textLength != 0
            if !isCleared, typing.advance(selection: richTextInputNode.selectedRange, textLength: textLength) != nil {
                self.setFormattingToolbarTyping(typing)
            } else {
                self.setFormattingToolbarTyping(nil)
            }
        }
        self.updateFormattingToolbarActiveActions()
    }

    /// With nothing selected and no word right before the caret, a format is for the text typed next. While such text is
    /// being typed, the buttons keep switching the formats of what follows. Returns false when the action is to change
    /// the text that is there.
    private func toggleFormattingToolbarTyping(_ action: ChatFormattingToolbarAction, richTextInputNode: ChatRichTextInputNode) -> Bool {
        let selection = richTextInputNode.selectedRange
        guard selection.length == 0, richTextInputNode.supportsTypingFormats else {
            return false
        }
        let isNative = richTextInputNode.usesNativeRichTextEngine
        let text = richTextInputNode.attributedText ?? NSAttributedString()
        let inlineActions = Set(formattingToolbarInlineAttributes.map { $0.action })
        if inlineActions.contains(action) {
            if self.formattingToolbarTyping == nil && chatFormattingToolbarWordRangeAtCaret(text: text.string, selection: selection) != nil {
                return false
            }
        } else if action == .quote || action == .code {
            // The native editor makes a block of an empty line itself.
            guard !isNative, chatFormattingToolbarCaretIsOnEmptyLine(text: text.string, selection: selection) else {
                return false
            }
        } else {
            return false
        }

        var typing: ChatFormattingToolbarTyping
        if let current = self.formattingToolbarTyping {
            typing = current
        } else {
            // What the text would be typed with anyway.
            let inherited: Set<ChatFormattingToolbarAction>
            if isNative {
                inherited = self.nativeFormattingToolbarActiveActions(richTextInputNode).intersection(inlineActions)
            } else {
                inherited = chatFormattingToolbarActiveActions(text: text, selection: selection)
            }
            typing = ChatFormattingToolbarTyping(actions: inherited, location: selection.location, textLength: text.length)
        }
        if typing.actions.contains(action) {
            typing.actions.remove(action)
        } else {
            typing.actions.insert(action)
            if action == .quote {
                typing.actions.remove(.code)
            } else if action == .code {
                typing.actions.remove(.quote)
            }
        }
        self.setFormattingToolbarTyping(typing)
        if action == .spoiler {
            self.updateInputSpoilersRevealed(animated: true)
        }
        self.updateFormattingToolbarActiveActions()
        return true
    }

    /// The Format menu's actions, gated as the menu gates them.
    private func formattingToolbarItems(interfaceState: ChatPresentationInterfaceState) -> [ChatFormattingToolbarItem] {
        let strings = interfaceState.strings
        let isSecretChat = interfaceState.chatLocation.peerId?.namespace == Namespaces.Peer.SecretChat

        var items: [ChatFormattingToolbarItem] = [
            ChatFormattingToolbarItem(action: .newLine, title: patchgramLocalized("New Line")),
            ChatFormattingToolbarItem(action: .clearFormatting, title: strings.TextFormat_PlainText)
        ]
        if !isSecretChat {
            items.append(ChatFormattingToolbarItem(action: .quote, title: strings.TextFormat_Quote))
            items.append(ChatFormattingToolbarItem(action: .spoiler, title: strings.TextFormat_Spoiler))
        }
        items.append(ChatFormattingToolbarItem(action: .bold, title: strings.TextFormat_Bold))
        items.append(ChatFormattingToolbarItem(action: .italic, title: strings.TextFormat_Italic))
        // The native editor has no dates to insert (`ChatRichTextFormatAction.date` does nothing there).
        if !isSecretChat && !self.usesNativeTextInput {
            items.append(ChatFormattingToolbarItem(action: .date, title: strings.TextFormat_Date))
        }
        items.append(ChatFormattingToolbarItem(action: .monospace, title: strings.TextFormat_Monospace))
        items.append(ChatFormattingToolbarItem(action: .link, title: strings.TextFormat_Link))
        items.append(ChatFormattingToolbarItem(action: .underline, title: strings.TextFormat_Underline))
        items.append(ChatFormattingToolbarItem(action: .strikethrough, title: strings.TextFormat_Strikethrough))
        items.append(ChatFormattingToolbarItem(action: .code, title: strings.TextFormat_Code))
        return items
    }

    private func performFormattingToolbarAction(_ action: ChatFormattingToolbarAction) {
        guard let richTextInputNode = self.richTextInputNode else {
            return
        }
        switch action {
        case .newLine:
            let transform: (ChatTextInputState) -> ChatTextInputState = { current in
                // A selection is kept and moves to the new line, with the caret after it.
                let selectionRange = current.selectionRange
                let updated = current.replacingFlatRange(NSRange(location: selectionRange.lowerBound, length: 0), with: "\n")
                if selectionRange.isEmpty {
                    return updated
                }
                let caret = selectionRange.upperBound + 1
                return ChatTextInputState(content: updated.content, selectionRange: caret ..< caret)
            }
            if !self.performLegacyFormatShortcut(transform) {
                self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                    return (transform(current), inputMode)
                }
            }
            return
        case .clearFormatting:
            if var typing = self.formattingToolbarTyping {
                typing.actions = []
                self.setFormattingToolbarTyping(typing)
            }
            self.formatAttributesPlainText(self)
            self.updateFormattingToolbarActiveActions()
            return
        default:
            break
        }

        if self.toggleFormattingToolbarTyping(action, richTextInputNode: richTextInputNode) {
            return
        }
        self.setFormattingToolbarTyping(nil)

        let isNative = richTextInputNode.usesNativeRichTextEngine
        let selectedRange = richTextInputNode.selectedRange
        if selectedRange.length == 0 {
            let wordRange = chatFormattingToolbarWordRange(text: richTextInputNode.attributedText?.string ?? "", selection: selectedRange)
            if isNative {
                // Quote and code take the caret's whole paragraph there, with or without a selection.
                if action != .quote && action != .code {
                    guard let wordRange else {
                        return
                    }
                    richTextInputNode.selectedRange = wordRange
                }
            } else if wordRange == nil {
                return
            }
        }

        if isNative {
            switch action {
            case .quote:
                let _ = self.performNativeFormatShortcut(.quote)
            case .spoiler:
                let _ = self.performNativeFormatShortcut(.spoiler)
            case .bold:
                let _ = self.performNativeFormatShortcut(.bold)
            case .italic:
                let _ = self.performNativeFormatShortcut(.italic)
            case .monospace:
                let _ = self.performNativeFormatShortcut(.monospace)
            case .link:
                self.formatAttributesLink(self)
            case .underline:
                let _ = self.performNativeFormatShortcut(.underline)
            case .strikethrough:
                let _ = self.performNativeFormatShortcut(.strikethrough)
            case .code:
                let _ = self.performNativeFormatShortcut(.code)
            case .date, .newLine, .clearFormatting:
                break
            }
            return
        }

        // The word is selected in the same state update that formats it, so the field never shows a selection of its
        // own in between.
        self.formatsWordBeforeCaret = true
        defer {
            self.formatsWordBeforeCaret = false
        }
        switch action {
        case .quote:
            self.formatAttributesQuote(self)
        case .spoiler:
            self.formatAttributesSpoiler(self)
        case .bold:
            self.formatAttributesBold(self)
        case .italic:
            self.formatAttributesItalic(self)
        case .date:
            self.selectWordBeforeCaretIfNeeded()
            self.formatAttributesDate(self)
        case .monospace:
            self.formatAttributesMonospace(self)
        case .link:
            self.selectWordBeforeCaretIfNeeded()
            self.formatAttributesLink(self)
        case .underline:
            self.formatAttributesUnderline(self)
        case .strikethrough:
            self.formatAttributesStrikethrough(self)
        case .code:
            self.formatAttributesCodeBlock(self)
        case .newLine, .clearFormatting:
            break
        }
    }

    private func selectWordBeforeCaretIfNeeded() {
        self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
            return (chatTextInputStateSelectingWordBeforeCaret(current), inputMode)
        }
    }
}

/// The formats that cover the whole selection, which are the ones their buttons would remove
/// (`chatTextInputAddFormattingAttribute`). Without a selection, those of the word the caret stands right after, since a
/// button works on that word; elsewhere, those the next typed text takes from the character before the caret
/// (`refreshChatTextInputTypingAttributes`).
func chatFormattingToolbarActiveActions(text: NSAttributedString, selection: NSRange) -> Set<ChatFormattingToolbarAction> {
    guard selection.location >= 0, NSMaxRange(selection) <= text.length else {
        return []
    }
    var range = selection
    var isInherited = false
    if range.length == 0 {
        guard text.length != 0 else {
            return []
        }
        if let wordRange = chatFormattingToolbarWordRangeAtCaret(text: text.string, selection: selection) {
            range = wordRange
        } else {
            range = NSRange(location: max(0, selection.location - 1), length: 1)
            isInherited = true
        }
    }

    func covers(_ attribute: NSAttributedString.Key, where matches: (Any) -> Bool = { _ in true }) -> Bool {
        var result = true
        text.enumerateAttribute(attribute, in: range, options: .longestEffectiveRangeNotRequired) { value, _, stop in
            if !(value.map(matches) ?? false) {
                result = false
                stop.pointee = true
            }
        }
        return result
    }

    // As in `chatTextInputAddFormattingAttribute`: the "\n" between paragraphs never carries an inline format.
    let string = text.string as NSString
    let nonSeparators = CharacterSet(charactersIn: "\n").inverted
    let skipsSeparators = string.rangeOfCharacter(from: nonSeparators, options: [], range: range).location != NSNotFound
    func coversText(_ attribute: NSAttributedString.Key) -> Bool {
        var result = true
        text.enumerateAttribute(attribute, in: range, options: .longestEffectiveRangeNotRequired) { value, runRange, stop in
            if value == nil {
                if skipsSeparators && string.rangeOfCharacter(from: nonSeparators, options: [], range: runRange).location == NSNotFound {
                    return
                }
                result = false
                stop.pointee = true
            }
        }
        return result
    }

    var result: Set<ChatFormattingToolbarAction> = []
    for (attribute, action) in formattingToolbarInlineAttributes where coversText(attribute) {
        result.insert(action)
    }
    if covers(ChatTextInputAttributes.textUrl) {
        result.insert(.link)
    }
    if covers(ChatTextInputAttributes.date) {
        result.insert(.date)
    }
    if covers(ChatTextInputAttributes.block, where: { ($0 as? ChatTextInputTextQuoteAttribute)?.kind == .quote }) {
        result.insert(.quote)
    } else if covers(ChatTextInputAttributes.block, where: { value in
        if case .code = (value as? ChatTextInputTextQuoteAttribute)?.kind {
            return true
        }
        return false
    }) {
        result.insert(.code)
    }
    if isInherited {
        result.formIntersection([.bold, .italic, .monospace, .quote, .code])
    }
    return result
}

/// The word the caret stands right after, or nil.
func chatFormattingToolbarWordRangeAtCaret(text: String, selection: NSRange) -> NSRange? {
    guard let range = chatFormattingToolbarWordRange(text: text, selection: selection), NSMaxRange(range) == selection.location else {
        return nil
    }
    return range
}

func chatFormattingToolbarCaretIsOnEmptyLine(text: String, selection: NSRange) -> Bool {
    let text = text as NSString
    guard selection.length == 0, selection.location <= text.length else {
        return false
    }
    let newline: unichar = 0x0a
    let startsLine = selection.location == 0 || text.character(at: selection.location - 1) == newline
    let endsLine = selection.location == text.length || text.character(at: selection.location) == newline
    return startsLine && endsLine
}

/// `state` with the word before the caret selected, or as it is when it has a selection or no such word.
func chatTextInputStateSelectingWordBeforeCaret(_ state: ChatTextInputState) -> ChatTextInputState {
    let selectionRange = state.selectionRange
    guard let range = chatFormattingToolbarWordRange(text: state.inputText.string, selection: NSRange(location: selectionRange.lowerBound, length: selectionRange.count)) else {
        return state
    }
    return ChatTextInputState(content: state.content, selectionRange: range.lowerBound ..< range.upperBound)
}
