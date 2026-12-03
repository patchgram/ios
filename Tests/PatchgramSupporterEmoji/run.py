from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Peers/PatchgramVerification.swift').read_text()
model = source[:source.index('public extension PatchgramVerification {')]
model = '\n'.join(line for line in model.splitlines() if not line.startswith('import '))
with tempfile.TemporaryDirectory(prefix='patchgram-supporter-emoji-') as directory:
    path = Path(directory) / 'main.swift'
    path.write_text('import Foundation\n' + model + '\n' + (Path(__file__).parent / 'main.swift').read_text())
    subprocess.run(['swift', str(path)], check=True)
