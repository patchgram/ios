import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import PatchgramLegacyUI

/// Finishes a Premium purchase or a device activation without sending anybody to the bot.
///
/// The server's link is a bot `/start` (`t.me/<bot>?start=premium_appstore_<claim>` or
/// `…premium_activate_<challenge>`). Instead of opening that chat, the account the link is meant for
/// starts the bot in the background; the bot answers in that chat with a one-time code (`PG-<code>`),
/// which this reads back from the account's own history and hands to the server. Reading it is the
/// proof that the app is signed in to that account: a link forwarded to somebody else puts the code
/// into the stranger's chat, which this device never sees.
///
/// `fallback` runs whenever the quiet path cannot finish — the link is not one of ours, the bot does
/// not resolve or answer, the server refuses the code — and opens the bot the old way, where the
/// confirmation button still works.
func patchgramConfirmThroughBot(context: AccountContext, url: URL, fallback: @escaping () -> Void) {
    guard let (botName, payload) = patchgramBotStartLink(url),
          payload.hasPrefix("premium_appstore_") || payload.hasPrefix("premium_activate_") else {
        fallback()
        return
    }
    let startedAt = Int32(Date().timeIntervalSince1970) - 5

    let code: Signal<String?, NoError> = context.engine.peers.resolvePeerByName(name: botName, referrer: nil)
    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
        if case let .result(peer) = result {
            return .single(peer)
        }
        return .complete()
    }
    |> take(1)
    |> mapToSignal { peer -> Signal<String?, NoError> in
        guard let peer, case let .user(user) = peer, user.botInfo != nil else {
            return .single(nil)
        }
        let botId = peer.id
        // The bot answers with exactly one message and sends nothing after it, so the chat's latest
        // message is the one to read.
        let reply: Signal<String?, NoError> = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Messages.TopMessage(id: botId)
        )
        |> map { message -> String? in
            guard let message, message.author?.id == botId, message.timestamp >= startedAt else {
                return nil
            }
            return patchgramBotConfirmCode(in: message.text)
        }
        |> filter { $0 != nil }
        |> take(1)
        // The subscription delivers the current top message first, so it does not matter if the bot
        // answers before it is subscribed; `startedAt` keeps an older code out.
        return (context.engine.messages.requestStartBot(botPeerId: botId, payload: payload)
        |> mapToSignal { _ -> Signal<String?, NoError> in
            return .complete()
        }
        |> then(reply))
        |> timeout(25.0, queue: .mainQueue(), alternate: .single(nil))
    }

    let _ = (code
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { code in
        guard let code else {
            fallback()
            return
        }
        PatchgramPremiumManager.shared.confirmWithBotCode(payload: payload, code: code) { confirmed in
            if !confirmed {
                fallback()
            }
        }
    }, completed: {})
}

/// The bot username and `/start` parameter of a `t.me/<bot>?start=…` or `tg://resolve?domain=…&start=…` link.
func patchgramBotStartLink(_ url: URL) -> (String, String)? {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return nil
    }
    let start = components.queryItems?.first(where: { $0.name == "start" })?.value
    let name: String?
    if components.scheme == "tg" {
        name = components.queryItems?.first(where: { $0.name == "domain" })?.value
    } else if let host = components.host?.lowercased(), host == "t.me" || host == "telegram.me" {
        name = components.path.split(separator: "/").first.map(String.init)
    } else {
        name = nil
    }
    guard let name, !name.isEmpty, let start, !start.isEmpty else {
        return nil
    }
    return (name, start)
}

/// The code in the bot's reply, written as `PG-<22 base64url characters>`.
func patchgramBotConfirmCode(in text: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: "PG-([A-Za-z0-9_-]{22})(?![A-Za-z0-9_-])") else {
        return nil
    }
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex.firstMatch(in: text, range: range), let codeRange = Range(match.range(at: 1), in: text) else {
        return nil
    }
    return String(text[codeRange])
}
