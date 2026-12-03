"""Host characterization of the production Shot selection gates (no app build).

Catches ordinary message/peer copy restrictions blocking local Shot, and secret
media accidentally being allowed. Model/UI stand-ins
replace unavailable iOS modules; the predicates and toolbar assignments are taken
from production rather than copied into this test.
"""
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]


def read(relative):
    return (root / relative).read_text()


def block(source, signature):
    start = source.index(signature)
    opening = source.index('{', start)
    depth = 1
    cursor = opening + 1
    while depth:
        depth += (source[cursor] == '{') - (source[cursor] == '}')
        cursor += 1
    return source[start:cursor]


utils = read('submodules/TelegramCore/Sources/Utils/MessageUtils.swift')
user_flags = block(read('submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramUser.swift'), 'public struct UserInfoFlags:')
cached_flags = block(read('submodules/TelegramCore/Sources/SyncCore/SyncCore_CachedUserData.swift'), 'public struct CachedUserFlags:')
message_source = read('submodules/Postbox/Sources/Message.swift')
message_flags = '\n'.join(line for line in message_source[message_source.index('public struct MessageFlags:'):message_source.index('public struct StoreMessageForwardInfo')].splitlines() if 'public static let' in line)
actions = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
start = actions.index('                if message.containsSecretMedia {')
end = actions.index('                for media in message.media {', start)
protection = actions[start:end]
panel = read('submodules/TelegramUI/Components/Chat/ChatMessageSelectionInputPanelNode/Sources/ChatMessageSelectionInputPanelNode.swift')
start = panel.index('        self.shotButton.isEnabled =')
end = panel.index('\n\n', start)
shot_state = panel[start:end]
# Use the real shared button's final enabled calculation, rather than assuming a
# dimmed glass icon means the button cannot receive a press.
button_update = block(panel, '    private func updateImpl(params: Params, transition: ComponentTransition)')
button_enabled = next(line.strip() for line in button_update.splitlines() if line.strip().startswith('let isEnabled ='))
button_assignment = next(line.strip() for line in button_update.splitlines() if line.strip().startswith('self.button.isEnabled ='))
content_data = read('submodules/TelegramUI/Sources/ChatControllerContentData.swift')
context_state_protection = next(line.strip() for line in content_data.splitlines() if line.strip().startswith('copyProtectionEnabled = cachedUserData.flags.'))
start = actions.index('        let isCopyProtected =', actions.index('        var isExpired ='))
context_protection = actions[start:actions.index('\n', start)]
start = actions.index('        if PatchgramRuntime.shot,', start)
context_shot_guard = actions[start:actions.index('            actions.append', start)].rstrip().removesuffix('{').rstrip()

stubs = r'''import Foundation
public typealias PeerId = Int
public protocol MessageAttribute {}
public class Peer {
    public let id: Int
    public let userFlags: UserInfoFlags
    init(_ id: Int, flags: UserInfoFlags = []) { self.id = id; self.userFlags = flags }
    var isScam: Bool { userFlags.contains(.isScam) }
    var isFake: Bool { userFlags.contains(.isFake) }
}
public final class TelegramUser: Peer {}
public struct ProtectionFlags: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    static let copyProtectionEnabled = ProtectionFlags(rawValue: 1)
}
public final class TelegramGroup: Peer { let flags: ProtectionFlags = [] }
public final class TelegramChannel: Peer { let flags: ProtectionFlags = [] }
public struct InlineBotMessageAttribute: MessageAttribute { let peerId: Int? }
public struct MessageFlags: OptionSet {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
MESSAGE_FLAGS
}
enum PatchgramRuntime { static var enableCopyProtectedContent = false; static let shot = true }
public final class Message {
    struct Id { let peerId: Int }
    struct Forward { let author: Peer? }
    let id = Id(peerId: 2)
    let author: Peer?
    let forwardInfo: Forward?
    let attributes: [MessageAttribute]
    let peers: [Int: Peer]
    let flags: MessageFlags
    let containsSecretMedia: Bool
    init(author: Peer, forwardAuthor: Peer? = nil, inlineBot: TelegramUser? = nil, flags: MessageFlags = [], secretMedia: Bool = false) {
        self.author = author
        self.forwardInfo = forwardAuthor.map { Forward(author: $0) }
        self.attributes = inlineBot.map { [InlineBotMessageAttribute(peerId: $0.id)] } ?? []
        self.peers = inlineBot.map { [$0.id: $0] } ?? [:]
        self.flags = flags
        self.containsSecretMedia = secretMedia
    }
MESSAGE_METHODS
}
struct CachedUserData { let flags: CachedUserFlags }
struct PresentationState { let copyProtectionEnabled: Bool }
func contextShotAvailable(message: Message, peerFlags: CachedUserFlags = [], overrideProtection: Bool = false) -> Bool {
    PatchgramRuntime.enableCopyProtectedContent = overrideProtection
    let cachedUserData = CachedUserData(flags: peerFlags)
    var copyProtectionEnabled = false
    CONTEXT_STATE_PROTECTION
    let chatPresentationInterfaceState = PresentationState(copyProtectionEnabled: copyProtectionEnabled)
    let isExpired = false
    let isAction = false
    let messages = [message]
    CONTEXT_PROTECTION
    _ = isCopyProtected
    CONTEXT_SHOT_GUARD { return true }
    return false
}
struct Actions { let isCopyProtected: Bool; let isShotProtected: Bool }
final class Button {
    var isEnabled = true
    var isImplicitlyDisabled = false
    final class NativeButton { var isEnabled = true }
    let button = NativeButton()
    var canPress: Bool {
        BUTTON_ENABLED
        BUTTON_ASSIGNMENT
        return button.isEnabled
    }
}
final class Panel {
    let shotButton = Button()
    var selectedMessages = Set<Int>()
    var actions: Actions?
    func update() {
SHOT_STATE
    }
}
func selectionPanel(message: Message, peerFlags: CachedUserFlags = [], overrideProtection: Bool = false, additionalMessages: [Message] = []) -> Panel {
    PatchgramRuntime.enableCopyProtectedContent = overrideProtection
    var isCopyProtected = false
    var isShotProtected = false
    func isPeerCopyProtected(_ peerId: Int) -> Bool? {
        peerFlags.contains(.copyProtectionEnabled) || peerFlags.contains(.myCopyProtectionEnabled) ? true : nil
    }
    for message in [message] + additionalMessages {
PROTECTION
    }
    let panel = Panel()
    panel.selectedMessages = [1]
    panel.actions = Actions(isCopyProtected: isCopyProtected, isShotProtected: isShotProtected)
    panel.update()
    return panel
}
'''

checks = r'''
let clean = TelegramUser(2)
for reputation: UserInfoFlags in [.isScam, .isFake, [.isScam, .isFake]] {
    let marked = TelegramUser(3, flags: reputation)
    let authorMessage = Message(author: marked)
    precondition(selectionPanel(message: authorMessage).shotButton.canPress, "reputation-only author blocked Shot")
    precondition(contextShotAvailable(message: authorMessage), "reputation-only author blocked contextual Shot")
    precondition(authorMessage.isScam == reputation.contains(.isScam))
    precondition(authorMessage.isFake == reputation.contains(.isFake))
    precondition(selectionPanel(message: Message(author: clean, forwardAuthor: marked)).shotButton.canPress, "reputation-only forward author blocked Shot")
    precondition(selectionPanel(message: Message(author: clean, inlineBot: marked)).shotButton.canPress, "reputation-only inline bot blocked Shot")
    let protected = Message(author: marked, flags: .CopyProtected)
    precondition(selectionPanel(message: protected).shotButton.canPress, "ordinary protected message blocked local Shot")
    precondition(!selectionPanel(message: authorMessage, additionalMessages: [Message(author: clean, secretMedia: true)]).shotButton.canPress, "mixed selection allowed secret media")
    precondition(selectionPanel(message: protected, overrideProtection: true).shotButton.canPress, "copy-protection preference ignored")
    for peerProtection: CachedUserFlags in [.copyProtectionEnabled, .myCopyProtectionEnabled] {
        precondition(selectionPanel(message: authorMessage, peerFlags: peerProtection).shotButton.canPress, "protected peer blocked local Shot")
        precondition(contextShotAvailable(message: authorMessage, peerFlags: peerProtection), "protected peer blocked contextual Shot")
        precondition(contextShotAvailable(message: authorMessage, peerFlags: peerProtection, overrideProtection: true), "contextual Shot ignored protection override")
        precondition(selectionPanel(message: authorMessage, peerFlags: peerProtection, overrideProtection: true).shotButton.canPress, "copy-protection preference ignored for peer")
    }
    precondition(!contextShotAvailable(message: Message(author: marked, secretMedia: true)), "contextual Shot allowed secret media")
    precondition(!selectionPanel(message: Message(author: marked, secretMedia: true)).shotButton.canPress, "secret media allowed")
    precondition(!selectionPanel(message: Message(author: marked, secretMedia: true), overrideProtection: true).shotButton.canPress, "preference bypassed secret media")
}
let empty = Panel()
empty.update()
precondition(!empty.shotButton.canPress, "empty selection allowed")
print("PASS: Shot accepts SCAM/FAKE author, forward and inline bot; contextual/selection agree on peer and my protection; ignores ordinary copy restrictions; blocks secret media and empty selection")
'''
methods = '\n'.join(block(utils, signature) for signature in ['var isScam: Bool', 'var isFake: Bool', 'func isCopyProtected() -> Bool'])
source = stubs.replace('MESSAGE_FLAGS', message_flags).replace('MESSAGE_METHODS', methods).replace('SHOT_STATE', shot_state).replace('BUTTON_ENABLED', button_enabled).replace('BUTTON_ASSIGNMENT', button_assignment).replace('CONTEXT_STATE_PROTECTION', context_state_protection).replace('CONTEXT_PROTECTION', context_protection).replace('CONTEXT_SHOT_GUARD', context_shot_guard).replace('PROTECTION', protection)
with tempfile.TemporaryDirectory(prefix='pg-shot-eligibility-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(user_flags + '\n' + cached_flags + '\n' + source + checks)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
