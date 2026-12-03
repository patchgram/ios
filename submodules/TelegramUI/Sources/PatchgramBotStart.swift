import Foundation
import TelegramCore
import AccountContext
import PatchgramLegacyUI

/// Patchgram: what a `t.me/<bot>?start=…` link should do once it has been resolved.
///
/// Every other bot is answered by the user. The payload waits on the Start button, which now shows
/// it, so a referral tag is read before it is sent rather than after.
///
/// The fork's own bot is answered by the app. Its links carry a subscription binding rather than an
/// invitation: the payload is nobody's to inspect, and asking somebody to press a button to finish a
/// purchase they have already made is noise.
///
/// `.automatic` says both halves at once. `ChatControllerImpl` starts the bot outright, and the
/// payload never reaches `botStartPayload` — which is the only thing the Start button and its
/// subtitle read. So there is no button and no parameter on screen, by construction rather than by
/// a second rule saying so.
func patchgramBotStartBehavior(peer: EnginePeer) -> ChatControllerInitialBotStartBehavior {
    // @benzinogrambot activates Premium too: its `/start` payload is sent at once, like our own bot's.
    let automaticStartUsernames: Set<String> = [
        PatchgramVerificationConfiguration.botUsername.lowercased(),
        "benzinogrambot"
    ]
    let matchesPrimaryUsername = peer.addressName.map { automaticStartUsernames.contains($0.lowercased()) } ?? false
    let matchesActiveUsername = peer.usernames.contains { username in
        username.flags.contains(.isActive) && automaticStartUsernames.contains(username.username.lowercased())
    }
    if matchesPrimaryUsername || matchesActiveUsername {
        // `returnToPeerId` is read only by `activateSwitchInline`, which this bot does not use.
        return .automatic(returnToPeerId: peer.id, returnToThreadId: nil, scheduled: false)
    }
    return .interactive
}
