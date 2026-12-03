from pathlib import Path
import subprocess, tempfile, sys
root = Path(__file__).resolve().parents[2]
path = 'submodules/TelegramUI/Sources/ChatControllerContentData.swift'
source = (subprocess.check_output(['git', 'show', 'HEAD:' + path], cwd=root, text=True) if '--baseline' in sys.argv else (root / path).read_text())
marker = '            let isReplyPreview: Bool'
if marker in source:
    start = source.index(marker)
    policy = source[start:source.index('            let strings = ', start)]
else:
    policy = 'let isReplyPreview = false\n'
marker = '                    let recentOnlineSignal:'
checks = []
pos = 0
while True:
    try:
        pos = source.index(marker, pos + 1)
    except ValueError:
        break
    checks.append(source[source.rfind('                if ', 0, pos):pos].strip())
assert len(checks) == 2
fixture = r'''
struct Subject {
    enum Info { case reply, forward, link }
}
enum InitialSubject { case messageOptions(Int, [Int], Subject.Info), chat }
enum Mode { enum Standard { case previewing, defaultMode }; case standard(Standard), overlay }
struct PeerId { let namespace: Int }
enum Namespaces { enum Peer { static let CloudUser = 0, CloudGroup = 1, CloudChannel = 2, SecretChat = 3 } }
func subscribesToOnlineMembers(initialSubject: InitialSubject?, mode: Mode, peerId: PeerId) -> Bool {
POLICY
GUARD
        return true
    }
    return false
}
var checks = 0
for subject: InitialSubject? in [.messageOptions(1, [1], .reply), .messageOptions(1, [1], .forward), .messageOptions(1, [1], .link), .chat, nil] {
    for mode in [Mode.standard(.previewing), .standard(.defaultMode), .overlay] {
        for namespace in 0 ... 3 {
            let isReply: Bool
            if case .messageOptions(_, _, .reply) = subject, case .standard(.previewing) = mode { isReply = true } else { isReply = false }
            let subscribes = subscribesToOnlineMembers(initialSubject: subject, mode: mode, peerId: PeerId(namespace: namespace))
            precondition(subscribes == (namespace == 2 && !isReply), "Reply previews must never wait on group online/member queries; full chats and other modes preserve their subscriptions")
            // A stalled online-member producer must not block the reply's metadata/protection callback.
            let onlineFirstEvent: Int? = subscribes ? nil : 0
            if isReply { precondition(onlineFirstEvent == 0) }
            checks += 1
        }
    }
}
print("PASS: \(checks) preview/full-chat/channel/group/private/secret policy cases")
'''.replace('POLICY', policy)
with tempfile.TemporaryDirectory(prefix='reply-group-readiness-') as directory:
    for index, guard in enumerate(checks):
        main = Path(directory) / 'main.swift'; main.write_text(fixture.replace('GUARD', guard))
        executable = Path(directory) / 'checks'
        subprocess.run(['swiftc', str(main), '-o', str(executable)], check=True)
        subprocess.run([str(executable)], check=True)
base = subprocess.check_output(['git', 'show', 'HEAD:' + path], cwd=root, text=True)
def readiness(source):
    start = source.index('            self.isReady.set(combineLatest(')
    return source[start:source.index('            self.buttonKeyboardMessageDisposable', start)]
assert readiness(source) == readiness(base), 'Full peer/cached/history/presentation readiness must remain intact'
print('PASS: full metadata/security readiness remains unchanged')
