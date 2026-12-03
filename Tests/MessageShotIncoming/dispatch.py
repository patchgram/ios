"""Run the actual asynchronous selection render guard against fresh message snapshots."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift').read_text()
start = source.index('        interfaceInteraction.patchgramShotSelectedMessages =')
start = source.index('                guard let self, PatchgramRuntime.shot,', start)
end = source.index(' else {', start)
guard = source[start:end]
fixture = '''import Foundation
enum PatchgramRuntime { static var shot = true }
struct Message {
    let id: Int
    let containsSecretMedia: Bool
    func _asMessage() -> Message { self }
}
struct Selection { let selectedIds: Set<Int> }
struct Interface { let selectionState: Selection? }
struct Presentation { let interfaceState: Interface }
final class Controller {
    let presentationInterfaceState: Presentation
    init(_ selected: Set<Int>) {
        presentationInterfaceState = Presentation(interfaceState: Interface(selectionState: Selection(selectedIds: selected)))
    }
    func callback(selectedIds: Set<Int>, messages: [Message]) -> () -> Bool {
        return { [weak self] in
            GUARD else { return false }
            return true
        }
    }
}
let controller = Controller([1, 2])
let plain = Message(id: 1, containsSecretMedia: false)
let second = Message(id: 2, containsSecretMedia: false)
let secret = Message(id: 2, containsSecretMedia: true)
precondition(controller.callback(selectedIds: [1, 2], messages: [plain, second])())
precondition(!controller.callback(selectedIds: [1, 2], messages: [plain, secret])(), "mixed secret selection rendered")
precondition(!controller.callback(selectedIds: [1, 2], messages: [plain])(), "partial selection rendered")
precondition(!controller.callback(selectedIds: [1], messages: [plain])(), "stale selection rendered")
PatchgramRuntime.shot = false
precondition(!controller.callback(selectedIds: [1, 2], messages: [plain, second])(), "disabled Shot rendered")
print("PASS: asynchronous Shot dispatch rejects secret, partial, stale and disabled selections")
'''.replace('GUARD', guard)
with tempfile.TemporaryDirectory(prefix='shot-dispatch-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
