# ChatFormattingToolbar

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram formatting toolbar

Appearance → Stickers & Emojis & Keyboard → "Formatting Toolbar" (`PatchgramSettings.formattingToolbar`, off by default,
mirrored to `PatchgramRuntime`; a profile field, `formattingToolbar` in the backend's `PROFILE_FIELDS`;
`pg://appearance/stickers-emojis-keyboard/formatting-toolbar`):
Swiftgram's row of formatting buttons (`SGInputToolbar`) between a chat's input field and the keyboard. The SwiftUI row
is `TelegramUI/Components/Chat/ChatFormattingToolbar`; its place in the panel and its actions are
`ChatTextInputPanelNode/Sources/ChatTextInputPanelFormattingToolbar.swift`.

- **It is part of the panel's height** (`formattingToolbarHeight`), and the field's maximum height is measured without
  it. It shows only over the system keyboard (`inputMode` `.text`, the field focused): the expanded emoji panel is laid
  out over `minimalHeight`, which does not count the row. Only a chat's own composer sets `supportsFormattingToolbar`.
- With nothing selected a format applies to the word the caret stands right after and leaves it selected, as in
  Swiftgram. Anywhere else (an empty field, after a space) it is for the text typed next
  (`ChatFormattingToolbarTyping`), and while that text is typed the buttons keep switching what follows; moving the
  caret or sending ends it. The legacy field's typed range is stamped before it is decorated, since
  `refreshChatTextInputTypingAttributes` only carries over bold, italic and monospace; the native editor types with
  `RichTextEditorView.typingFormats`. Quote and Code wait for the first character only on an empty line of the legacy
  field.
- An action runs at once. Swiftgram's 0.3 s wait for the glass press animation is gone: a second tap within it dropped
  the first.
- The button of a format the text already has is filled with the theme's check colour
  (`updateFormattingToolbarActiveActions`; the chat pushes its state through the long `updateInputTextState(_:keep…)`,
  so both overloads refresh it). It is read from the text on every text and selection change, never kept from
  the tap, so it also follows the caret: a format lights up when it covers the whole selection (then the button removes
  it) or, without one, the word the caret stands right after. The native editor answers from its own state
  (`activeFormatActions`).
- The native editor runs its own commands (`performNativeFormatShortcut`): the input-state path would flatten its
  blocks. It has no Date button, since that editor has no dates to insert.
