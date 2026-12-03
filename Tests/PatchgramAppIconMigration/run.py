from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='patchgram-icon-migration-') as directory:
    binary = Path(directory) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(root / 'submodules/PatchgramChatFeatures/Sources/PatchgramAppIconMigration.swift'), str(root / 'Tests/PatchgramAppIconMigration/main.swift'), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
