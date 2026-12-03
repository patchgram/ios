"""Build the isolated UIKit regression host, not Patchgram or any Bazel target.

Install the printed .app on an already booted simulator, then launch
cc.patchgram.blackholeprobe. Look for BLACK_HOLE_UIKIT_TESTS_PASSED in stdout.
The app also writes before/middle/late/after PNGs into its Documents directory.
"""
import os
import platform
import plistlib
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[3]
output = Path(tempfile.mkdtemp(prefix="bg-black-hole-uikit-"))
app = output / "Probe.app"
app.mkdir()
sources = root / "submodules/TelegramUI/Components/ChatBlackHoleEffect/Sources"
for source in sources.glob("*.swift"):
    # Compile production bodies together; only module imports differ in this isolated host.
    (output / source.name).write_text(source.read_text().replace("import Display\n", "").replace("import MeshTransform\n", ""))
mesh = root / "submodules/TelegramUI/Components/MeshTransform"
(output / "MeshTransform.swift").write_text((mesh / "Sources/MeshTransform.swift").read_text().replace("import MeshTransformApi\n", ""))
(output / "Mesh.h").write_text((mesh / "MeshTransformApi/PublicHeaders/MeshTransformApi/MeshTransformApi.h").read_text())
completion = (root / "submodules/Display/Source/CAAnimationUtils.swift").read_text()
(output / "Completion.swift").write_text(completion[:completion.index("private func adjustFrameRate")].replace("import UIKitRuntimeUtils\n", ""))
(output / "Probe.swift").write_text(Path(__file__).with_name("Probe.swift").read_text())
(app / "Info.plist").write_bytes(plistlib.dumps({
    "CFBundleIdentifier": "cc.patchgram.blackholeprobe", "CFBundleName": "Black Hole Regression",
    "CFBundleExecutable": "Probe", "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0",
    "CFBundlePackageType": "APPL", "LSRequiresIPhoneOS": True, "MinimumOSVersion": "15.0",
    "UILaunchScreen": {}, "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    "UIDeviceFamily": [1, 2],
}))
env = dict(os.environ)
env.pop("SDKROOT", None)
sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True, env=env).strip()
command = ["xcrun", "swiftc", "-O", "-sdk", sdk, "-target", f"{platform.machine()}-apple-ios15.0-simulator", "-import-objc-header", str(output / "Mesh.h")]
subprocess.run(command + [str(source) for source in output.glob("*.swift")] + ["-o", str(app / "Probe")], check=True, env=env)
subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
print(app)
