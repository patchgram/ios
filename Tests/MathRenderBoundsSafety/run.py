from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='math-render-bounds-') as temp:
    exe = Path(temp) / 'test'
    subprocess.run(['xcrun', 'swiftc', str(root / 'third-party/SwiftMath/Sources/MathRender/MTMathRenderBounds.swift'), str(Path(__file__).with_name('main.swift')), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True, timeout=10)
