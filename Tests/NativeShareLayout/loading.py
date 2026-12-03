"""Exercise the production recipient pipeline with the real SwiftSignalKit sources."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenState.swift').read_text()
pipeline = re.search(r'if query.isEmpty \{.*?(signal = context.engine.messages.chatListPeers\(.*?)(?=\n        \} else)', source, re.S).group(1)
items = (root / 'submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenItemsView.swift').read_text()
activity = re.search(r'if (.+?) \{ self.activity.startAnimating\(\)', items).group(1)
fixture = '''import Foundation
struct LoadingModel { let isSearching: Bool }
func showsActivity(isLoading: Bool, peers: [Int], searching: Bool) -> Bool {
    let model = LoadingModel(isSearching: searching)
    _ = model
    return ACTIVITY
}
for searching in [false, true] {
    precondition(showsActivity(isLoading: true, peers: [], searching: searching), "share hides loading activity outside search")
    precondition(!showsActivity(isLoading: false, peers: [], searching: searching))
    precondition(!showsActivity(isLoading: true, peers: [10], searching: searching))
}
final class Messages {
    var observer: Subscriber<([Int], Bool), NoError>?
    var active = false
    func chatListPeers(group: Int, filterPredicate: Int?, count: Int) -> Signal<([Int], Bool), NoError> {
        Signal { subscriber in
            self.observer = subscriber
            self.active = true
            subscriber.putNext(([], false))
            return ActionDisposable { self.active = false }
        }
    }
}
struct Engine { let messages: Messages }
struct Context { let engine: Engine }
extension Int { static var root: Int { 0 } }
let messages = Messages()
let context = Context(engine: Engine(messages: messages))
let predicate: Int? = nil
let signal: Signal<([Int], Bool), NoError>
PIPELINE
var received: [[Int]] = []
let disposable = signal.start(next: { received.append($0.0) })
precondition(messages.active, "share disposed its chat-list view after the initial empty snapshot")
messages.observer?.putNext(([10, 20], false))
precondition(received.last == [10, 20], "share ignored recipients loaded after an empty snapshot")
messages.observer?.putNext(([20, 10, 30], true))
precondition(received.last == [20, 10, 30], "share froze the recipient snapshot")
disposable.dispose()
precondition(!messages.active, "share leaked its chat-list subscription")
messages.observer?.putNext(([99], false))
precondition(received.last == [20, 10, 30], "disposed share still accepts updates")
print("PASS: share survives empty first snapshot, updates recipients and disposes its view")
'''.replace('PIPELINE', pipeline).replace('ACTIVITY', activity)
kit = root / 'submodules/SSignalKit/SwiftSignalKit/Source'
files = ['Atomic.swift', 'Bag.swift', 'Disposable.swift', 'Subscriber.swift', 'Signal.swift', 'Signal_Single.swift', 'Signal_Take.swift', 'Signal_Mapping.swift']
with tempfile.TemporaryDirectory(prefix='share-loading-') as directory:
    temp = Path(directory)
    (temp / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', *[str(kit / name) for name in files], str(temp / 'main.swift'), '-o', str(temp / 'checks')], check=True)
    subprocess.run([str(temp / 'checks')], check=True)
