import Foundation
import Display
import TelegramCore
import AccountContext
import PatchgramDesignCore

/// Patchgram "Disable read messages": transcribing a voice or round message with Telegram's
/// transcription asks the server (`messages.transcribeAudio`), which shows the account online and
/// marks the message as listened for its sender, whatever the suppression holds back. So in a chat
/// whose receipts are hidden, the first transcription of each message asks first. Apple's on-device
/// transcription sends nothing, so it never asks.
private var patchgramConfirmedTranscriptionMessageIds = Set<EngineMessage.Id>()

/// Returns false when no warning is needed, and the caller goes on. Otherwise presents the alert
/// (through `textAlertController`, which draws the Old Design alert itself), returns true so the
/// caller stops, and calls `completion` on Continue, by when the message counts as confirmed.
public func patchgramConfirmTranscriptionReceipt(context: AccountContext, message: EngineMessage, usesServerTranscription: Bool, present: (ViewController) -> Void, completion: @escaping () -> Void) -> Bool {
    let needsWarning = usesServerTranscription
        && message.flags.contains(.Incoming)
        && PatchgramRuntime.readReceiptsHidden(peerId: message.id.peerId)
        && !patchgramConfirmedTranscriptionMessageIds.contains(message.id)
    guard needsWarning else {
        return false
    }
    let messageId = message.id
    let alert = textAlertController(context: context, title: patchgramLocalized("Transcription is not hidden"), text: patchgramLocalized("Transcribing this message shows you online and marks it as listened for the sender, even with read messages disabled."), actions: [
        TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
        TextAlertAction(type: .defaultAction, title: patchgramLocalized("Continue"), action: {
            patchgramConfirmedTranscriptionMessageIds.insert(messageId)
            completion()
        })
    ])
    present(alert)
    return true
}
