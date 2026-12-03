import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramCore/Sources/Utils/MessageUtils.swift').read_text()
start = source.index('    func effectivelyIncoming(_ accountPeerId: PeerId) -> Bool {')
end = source.index('\n    func effectivelyFailed', start)
method = source[start:end]
production = (root / 'submodules/TelegramCore/Sources/PatchgramShotIncomingMessageAttribute.swift').read_text().replace('import Postbox', '')
stubs = '''import Foundation
public typealias PeerId = Int
public protocol MessageAttribute {}
public class PostboxDecoder {}
public class PostboxEncoder {}
public class Peer { public let id: Int; init(_ id: Int) { self.id = id } }
public class TelegramChannel: Peer { enum Info { case broadcast, group }; let info = Info.broadcast }
public struct MessageFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; static let Incoming = MessageFlags(rawValue: 1) }
public final class Message {
    struct Id: Equatable { let peerId: Int }
    struct Source { let originalOutgoing: Bool; let originalAuthor: Int? }
    struct Forward { let author: Peer? }
    let id: Id
    let author: Peer?
    let flags: MessageFlags
    let attributes: [MessageAttribute]
    let text: String
    let peers: [Int: Peer] = [:]
    let sourceAuthorInfo: Source? = nil
    let forwardInfo: Forward? = nil
    init(peerId: Int, author: Peer?, flags: MessageFlags = [], attributes: [MessageAttribute] = [], text: String = "original") {
        id = Id(peerId: peerId); self.author = author; self.flags = flags; self.attributes = attributes; self.text = text
    }
    func withUpdatedFlags(_ flags: MessageFlags) -> Message { Message(peerId: id.peerId, author: author, flags: flags, attributes: attributes, text: text) }
    func withUpdatedAttributes(_ attributes: [MessageAttribute]) -> Message { Message(peerId: id.peerId, author: author, flags: flags, attributes: attributes, text: text) }
}
'''
checks = '''
let me = Peer(1)
for peerId in [1, 2, 3] {
    let original = Message(peerId: peerId, author: me)
    let preview = patchgramShotMessage(original, accountPeerId: 1, showOwnMessagesAsIncoming: true)
    precondition(preview.effectivelyIncoming(1))
    precondition(!original.effectivelyIncoming(1) && original.attributes.isEmpty && original.flags.isEmpty)
    precondition(preview.author === original.author && preview.id == original.id && preview.text == original.text)
    precondition(patchgramShotMessage(original, accountPeerId: 1, showOwnMessagesAsIncoming: false) === original)
}
let received = Message(peerId: 2, author: Peer(2), flags: .Incoming)
precondition(patchgramShotMessage(received, accountPeerId: 1, showOwnMessagesAsIncoming: true) === received)
let decoded = PatchgramShotIncomingMessageAttribute(decoder: PostboxDecoder())
precondition(!decoded.isPreview)
print("PASS: Shot incoming copies preserve originals, author and identity; off mode and received messages unchanged")
'''
with tempfile.TemporaryDirectory(prefix='pg-shot-incoming-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(stubs + '\nextension Message {\n' + method + '\n}\n' + production + checks)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
