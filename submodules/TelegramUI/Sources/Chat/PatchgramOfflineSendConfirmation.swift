import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import PresentationDataUtils
import PatchgramDesignCore

/// Patchgram "Always offline" ▸ "Warn before sending".
///
/// The server counts a send as activity: it shows the account online until the offline status that
/// TelegramCore sends right after it lands (`Network.patchgramReassertOffline`), and the account's
/// last seen becomes "just now". Nothing on the client can prevent that, so with the warning on every
/// send from a chat asks first, and Cancel sends nothing.
extension ChatControllerImpl {
    /// A confirmed send keeps its confirmation for this long, so the parts one send is split into
    /// (a forward of protected media and the rest, a voice message after its preview) ask only once.
    static let patchgramOfflineSendConfirmationWindow: Double = 1.5

    /// Calls `completion` at once when no warning is needed. Ask before any send-side mutation, so
    /// that Cancel leaves the draft, the recording and the selection as they were.
    func patchgramConfirmSendingWhileOffline(completion: @escaping () -> Void) {
        guard PatchgramRuntime.warnsBeforeSendingWhileOffline else {
            completion()
            return
        }
        if CFAbsoluteTimeGetCurrent() < self.patchgramOfflineSendConfirmedUntil {
            completion()
            return
        }
        guard self.patchgramSendConfirmation == nil else {
            return
        }
        let alert = textAlertController(context: self.context, title: patchgramLocalized("You will appear online"), text: patchgramLocalized("Sending a message shows you online for a moment, and your last seen changes to just now."), actions: [
            TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: { [weak self] in
                self?.patchgramSendConfirmation = nil
            }),
            TextAlertAction(type: .defaultAction, title: patchgramLocalized("Continue"), action: { [weak self] in
                guard let self else {
                    return
                }
                self.patchgramSendConfirmation = nil
                self.patchgramOfflineSendConfirmedUntil = CFAbsoluteTimeGetCurrent() + ChatControllerImpl.patchgramOfflineSendConfirmationWindow
                completion()
            })
        ])
        self.patchgramSendConfirmation = alert
        self.present(alert, in: .window(.root))
    }
}
