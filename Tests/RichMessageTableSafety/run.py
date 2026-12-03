from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='patchgram-table-safety-') as directory:
    executable = Path(directory) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(root / 'submodules/TelegramCore/Sources/SyncCore/InstantPageTableSafety.swift'), str(root / 'Tests/RichMessageTableSafety/main.swift'), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True, timeout=10)
