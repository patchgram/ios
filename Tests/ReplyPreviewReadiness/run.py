from pathlib import Path
import subprocess, tempfile, sys
root = Path(__file__).resolve().parents[2]
node_path = 'submodules/TelegramUI/Sources/ChatControllerNode.swift'
source = (subprocess.check_output(['git', 'show', 'HEAD:' + node_path], cwd=root, text=True) if '--baseline' in sys.argv else (root / node_path).read_text())
start = source.index('            case let .reply(reply):')
body = source[start:source.index('                source = .custom(', start)].split('\n', 1)[1]
body = body.replace('TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)', '0')
fixture = r'''
struct NoError {}
struct Signal<Value, Error> {
    let value: Value?
    let time: Int?
    static func single(_ value: Value) -> Self { Self(value: .some(value), time: 0) }
    static func never() -> Self { Self(value: nil, time: nil) }
}
infix operator |> : AdditionPrecedence
func |> <A, B, E>(lhs: Signal<A, E>, rhs: (Signal<A, E>) -> Signal<B, E>) -> Signal<B, E> { rhs(lhs) }
func map<A, B, E>(_ f: @escaping (A) -> B) -> (Signal<A, E>) -> Signal<B, E> {
    return { source in
        guard let time = source.time, let value = source.value else { return .never() }
        return Signal(value: .some(f(value)), time: time)
    }
}
func mapToSignal<A, B, E>(_ f: @escaping (A) -> Signal<B, E>) -> (Signal<A, E>) -> Signal<B, E> {
    return { source in
        guard let time = source.time, let value = source.value else { return .never() }
        let next = f(value)
        return Signal(value: next.value, time: next.time.map { time + $0 })
    }
}
func combineLatest<A, B, E>(_ a: Signal<A, E>, _ b: Signal<B, E>) -> Signal<(A, B), E> {
    guard let ta = a.time, let tb = b.time, let va = a.value, let vb = b.value else { return .never() }
    return Signal(value: .some((va, vb)), time: max(ta, tb))
}
struct EnginePeer { func _asPeer() -> EnginePeer { self } }
struct Message { let id: Int; let timestamp: Int }
struct Postbox {
    let storedMessages: [Message]
    func messagesAtIds(_ ids: [Int]) -> Signal<[Message], NoError> { .single(storedMessages.filter { ids.contains($0.id) }) }
}
struct Account { let postbox: Postbox; let peerId = 42 }
struct DataSource {
    let peer: EnginePeer?
    let delay: Int
    func get(_ id: Int) -> Signal<EnginePeer?, NoError> { Signal(value: .some(peer), time: delay) }
}
struct Engine { let data: DataSource }
struct Context { let engine: Engine; let account: Account }
func replyMessages(context: Context, messageIds: [Int]) -> Signal<([Message], Int32, Bool), NoError> {
BODY
    return messages
}
for peer in [nil, EnginePeer()] {
    for delay in [0, 500, 3000] {
        let context = Context(engine: Engine(data: DataSource(peer: peer, delay: delay)), account: Account(postbox: Postbox(storedMessages: [Message(id: 1, timestamp: 1), Message(id: 2, timestamp: 2)])))
        let result = replyMessages(context: context, messageIds: [1, 2])
        precondition(result.time == 0, "Reply rendering must not wait for an unused own-account peer, even if missing or delayed")
        precondition(result.value!.0.map { $0.id } == [2, 1] && result.value!.1 == 2 && !result.value!.2)
        let missing = replyMessages(context: context, messageIds: [3])
        precondition(missing.time == 0 && missing.value!.0.isEmpty, "A missing target must not invent a replacement message")
    }
}
print("PASS: 12 delayed/missing own-peer and missing-target cases; actual reply messages preserve order, count and load state")
'''.replace('BODY', body)
with tempfile.TemporaryDirectory(prefix='reply-preview-readiness-') as directory:
    main = Path(directory) / 'main.swift'; main.write_text(fixture)
    executable = Path(directory) / 'checks'
    subprocess.run(['swiftc', str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
# Existing readiness also applies content protection before exposing the preview.
readiness_path = 'submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift'
current = (root / readiness_path).read_text()
baseline = subprocess.check_output(['git', 'show', 'HEAD:' + readiness_path], cwd=root, text=True)
def readiness(source):
    start = source.index('    func reloadCachedData()')
    return source[start:source.index('\n    func loadDisplayNodeImpl()', start)]
assert readiness(current) == readiness(baseline), 'Preserve full chat content, wallpaper and presentation readiness (including content protection)'
assert 'quote: reply.quote.flatMap' in source[start:], 'Preserve quote selection parameters'
print('PASS: original content/protection readiness and quote selection remain intact')
