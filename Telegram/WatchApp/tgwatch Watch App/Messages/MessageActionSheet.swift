import SwiftUI

/// Long-press menu for one message: quick reactions on top, then the actions the message
/// admits. watchOS has no context menus, so this is a sheet — the platform's own idiom for
/// "act on the thing under your finger".
///
/// Permission questions (can this really be revoked for everyone? may I still edit?) are
/// deliberately NOT answered locally: the server is the authority, a refusal comes back as an
/// error the history store already surfaces in its banner. The sheet only prunes what is
/// structurally impossible — editing someone else's message, or a non-text one.
struct MessageActionSheet: View {
    let bubble: MessageBubble
    let onReact: (String) -> Void
    let onEdit: () -> Void
    let onDelete: (_ revoke: Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    /// The phone's default quick row. Sending one the chat forbids returns a server error,
    /// which the store's banner shows — same contract as every other action here.
    private static let quickReactions = ["👍", "❤️", "🔥", "😁", "😢", "👎"]

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Self.quickReactions, id: \.self) { emoji in
                        Button {
                            onReact(emoji)
                            dismiss()
                        } label: {
                            Text(emoji).font(.system(size: 20))
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 4)

                if bubble.canEdit {
                    Button {
                        dismiss()
                        onEdit()
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }

                if bubble.isOutgoing {
                    Button(role: .destructive) {
                        dismiss()
                        onDelete(true)
                    } label: {
                        Label("Delete for everyone", systemImage: "trash")
                    }
                }

                Button(role: .destructive) {
                    dismiss()
                    onDelete(false)
                } label: {
                    Label("Delete for me", systemImage: "trash")
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

/// The edit sheet: one text field pre-filled with the current body, Save sends the edit.
struct MessageEditSheet: View {
    let originalText: String
    let onSave: (String) -> Void

    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(originalText: String, onSave: @escaping (String) -> Void) {
        self.originalText = originalText
        self.onSave = onSave
        self._text = State(initialValue: originalText)
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Message", text: $text)
            Button("Save") {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed != originalText {
                    onSave(trimmed)
                }
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 4)
    }
}
