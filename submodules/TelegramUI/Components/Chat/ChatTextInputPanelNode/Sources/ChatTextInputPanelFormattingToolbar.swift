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
                formattingToolbarView.cancelPendingAction()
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
            formattingToolbarView = ChatFormattingToolbarView(hasSelection: { [weak self] in
                return (self?.richTextInputNode?.selectedRange.length ?? 0) > 0
            }, action: { [weak self] action in
                self?.performFormattingToolbarAction(action)
            })
            formattingToolbarView.frame = frame
            formattingToolbarView.alpha = 0.0
            self.formattingToolbarView = formattingToolbarView
            self.view.addSubview(formattingToolbarView)
        }
        formattingToolbarView.update(
            items: self.formattingToolbarItems(interfaceState: interfaceState),
            isDark: interfaceState.theme.overallDarkAppearance,
            usesGlass: !PatchgramDesign.isLegacyDesignEnabled
        )
        // A recording keeps the row's place, so that the panel does not move under the finger holding the button.
        let isRecording = interfaceState.inputTextPanelState.mediaRecordingState != nil
        formattingToolbarView.isUserInteractionEnabled = !isRecording
        transition.updateAlpha(layer: formattingToolbarView.layer, alpha: isRecording ? 0.0 : 1.0)
        return self.formattingToolbarSpacing + ChatFormattingToolbarView.height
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
            self.formatAttributesPlainText(self)
            return
        default:
            break
        }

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

/// `state` with the word before the caret selected, or as it is when it has a selection or no such word.
func chatTextInputStateSelectingWordBeforeCaret(_ state: ChatTextInputState) -> ChatTextInputState {
    let selectionRange = state.selectionRange
    guard let range = chatFormattingToolbarWordRange(text: state.inputText.string, selection: NSRange(location: selectionRange.lowerBound, length: selectionRange.count)) else {
        return state
    }
    return ChatTextInputState(content: state.content, selectionRange: range.lowerBound ..< range.upperBound)
}
