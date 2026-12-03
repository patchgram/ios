"""Exercise production start commands and the production chunk-player seek switch.

Only the UIKit wrapper/decoder are stubbed; no application or simulator is built.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
def body(source, marker):
    start = source.index(marker)
    brace = source.index('{', start)
    depth = 1
    end = brace + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

shared = (root / 'submodules/TelegramUI/Sources/SharedMediaPlayer.swift').read_text()
start = shared.index('switch scheduledPlaybackAction {')
start = shared.index('case let .instantVideo(node):', start)
commands = body(shared[start:], 'if let scheduledStartTime = scheduledStartTime')
# Include the paired else branch too.
tail = shared[start + shared[start:].index(commands) + len(commands):]
commands += ' ' + body(tail, 'else')
overlay = body((root / 'submodules/TelegramUI/Sources/OverlayInstantVideoNode.swift').read_text(), 'func playOnceWithSound(')
player = body((root / 'submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift').read_text(), 'public func playOnceWithSound(')
fixture = r"""
import Foundation
enum MediaPlayerSeek { case automatic, none, start, timecode(Double) }
final class ChunkPlayer {
    var isPlaying = false
    var isSoundEnabled = false
    var position: Double = 0
    func resetMediaDataStarvation() {}
    func updateInternalState() {}
    func seek(timestamp: Double, play: Bool?) { position = timestamp }
    PLAYER
}
final class UniversalVideo {
    let player = ChunkPlayer()
    func playOnceWithSound(playAndRecord: Bool, seek: MediaPlayerSeek = .start) {
        player.playOnceWithSound(playAndRecord: playAndRecord, seek: seek)
    }
}
final class Overlay {
    let videoNode = UniversalVideo()
    func seek(_ time: Double) { videoNode.player.seek(timestamp: time, play: nil) }
    OVERLAY
}
func start(_ node: Overlay, _ scheduledStartTime: Double?) {
    let controlPlaybackWithProximity = false
    COMMANDS
}
var failures = 0
for (saved, expected) in [(Optional(42.0), 42.0), (nil, 0.0), (Optional(0.0), 0.0)] {
    let node = Overlay()
    node.seek(7)
    start(node, saved)
    if node.videoNode.player.position != expected || !node.videoNode.player.isSoundEnabled {
        failures += 1
        print("FAIL: saved position \(String(describing: saved)) resulted in \(node.videoNode.player.position)")
    }
}
print("Round video start: \(3 - failures)/3 checks passed")
if failures > 0 { exit(1) }
""".replace('PLAYER', player).replace('OVERLAY', overlay).replace('COMMANDS', commands)
with tempfile.TemporaryDirectory(prefix='voice-round-start-') as folder:
    path = Path(folder)
    (path / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'tests')], check=True)
    subprocess.run([str(path / 'tests')], check=True)
