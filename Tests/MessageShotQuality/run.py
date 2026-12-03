import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
production = (root / 'submodules/TelegramUI/Components/Chat/MessageShotScreen/Sources/MessageShotImageQuality.swift').read_text()
checks = '''
func check(_ size: CGSize, requested: CGFloat = 4) {
    let scale = MessageShotImageQuality.exportScale(requested: requested, size: size)
    precondition(scale > 0 && scale <= requested)
    precondition(size.width * scale * size.height * scale <= 24_000_000.01, "bitmap exceeds memory budget")
    precondition(max(size.width, size.height) * scale <= 16_000.01, "bitmap exceeds maximum side")
}
precondition(MessageShotImageQuality.renderScale == 4)
for size in [CGSize(width: 321, height: 122), CGSize(width: 390, height: 700), CGSize(width: 448, height: 764)] {
    check(size)
    precondition(MessageShotImageQuality.exportScale(requested: 4, size: size) == 4, "ordinary and framed shots keep 4x density")
}
check(CGSize(width: 430, height: 100_000))
check(CGSize(width: 5_000, height: 5_000))
check(CGSize(width: 25_000, height: 200))
check(CGSize(width: 390, height: 2_000), requested: 2)
print("PASS: ordinary/framed shots retain 4x; long and wide shots stay within pixel and side limits")
'''
with tempfile.TemporaryDirectory(prefix='bg-shot-quality-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(production + '\n' + checks)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
