#!/usr/bin/env python3
"""Exercise the production snapshot pipeline with real SwiftSignalKit cancellation."""
from pathlib import Path
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Sources/SharedMediaPlayer.swift').read_text()
start = source.index('(playlist.state', source.index('self.stateDisposable ='))
end = source.index('.startStrict(next:', start)
pipeline = source[start:end]
if '--baseline' in sys.argv:
    pipeline = pipeline.replace('                |> deliverOnMainQueue\n', '')
    pipeline = pipeline[:-1] + '\n        |> deliverOnMainQueue)'
fixture = r"""
import Foundation
import SwiftSignalKit
struct Item { let playbackData: Int }
struct SharedMediaPlaylistState { let item: Item? }
struct VoicePlaybackCacheSnapshot { let timestamp: Double? }
enum PatchgramRuntime { static var rememberVoicePlayback = true }
struct AccountId { let int64: Int64 = 1 }
struct Account { let id = AccountId() }
struct Engine { let account = Account() }
let emitted = DispatchSemaphore(value: 0)
let io = DispatchQueue(label: "snapshot-test")
func voiceMessagePlaybackResumeSnapshot(engine: Engine, accountId: Int64, message: Int, file: Int) -> Signal<VoicePlaybackCacheSnapshot, NoError> {
    Signal { subscriber in
        io.async {
            subscriber.putNext(VoicePlaybackCacheSnapshot(timestamp: Double(message)))
            subscriber.putCompletion()
            emitted.signal()
        }
        return EmptyDisposable
    }
}
final class Playlist {
    let pipe = ValuePipe<SharedMediaPlaylistState>()
    var state: Signal<SharedMediaPlaylistState, NoError> { pipe.signal() }
    func select(_ id: Int) { pipe.putNext(SharedMediaPlaylistState(item: Item(playbackData: id))) }
}
final class Player {
    let engine = Engine()
    let playlist = Playlist()
    var stateValue: SharedMediaPlaylistState? = SharedMediaPlaylistState(item: Item(playbackData: 1))
    var stateDisposable: Disposable?
    var delivered: [Int] = []
    func resumableVoiceItem(_ item: Item?) -> (Int, Int)? {
        item.map { ($0.playbackData, $0.playbackData) }
    }
    func connect() {
        self.stateDisposable = PIPELINE.startStrict(next: { [weak self] value in
            self?.stateValue = value.0
            self?.delivered.append(value.0.item!.playbackData)
        })
    }
}
let player = Player()
player.connect()
player.playlist.select(2)
if emitted.wait(timeout: .now() + 5) != .success { print("FAIL: read timed out"); exit(1) }
// B has enqueued delivery, but A is selected synchronously before main drains it.
player.playlist.select(1)
DispatchQueue.main.async {
    guard player.delivered == [1], player.stateValue?.item?.playbackData == 1 else {
        print("FAIL: stale snapshot installed after cancellation: \(player.delivered)")
        exit(1)
    }
    player.playlist.select(3)
    if emitted.wait(timeout: .now() + 5) != .success { print("FAIL: second read timed out"); exit(1) }
    DispatchQueue.main.async {
        guard player.delivered == [1, 3] else { print("FAIL: latest snapshot missing"); exit(1) }
        player.stateDisposable?.dispose()
        print("Playlist snapshots: 2/2 checks passed")
        exit(0)
    }
}
RunLoop.main.run()
""".replace('PIPELINE', pipeline)
with tempfile.TemporaryDirectory(prefix='voice-playlist-') as folder:
    path = Path(folder)
    subprocess.run(['xcrun', 'swiftc', '-emit-library', '-emit-module', '-module-name', 'SwiftSignalKit',
        *map(str, sorted((root / 'submodules/SSignalKit/SwiftSignalKit/Source').glob('*.swift'))),
        '-o', str(path / 'libSwiftSignalKit.dylib'), '-emit-module-path', str(path / 'SwiftSignalKit.swiftmodule')], check=True)
    (path / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-I', str(path), '-L', str(path), '-lSwiftSignalKit', str(path / 'main.swift'), '-o', str(path / 'tests')], check=True)
    subprocess.run([str(path / 'tests')], check=True, timeout=15)
