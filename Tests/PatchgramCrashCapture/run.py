#!/usr/bin/env python3
"""Exercise the real native recorder in crashing child processes on macOS."""
import pathlib
import platform
import re
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
native = root / "submodules/PatchgramCrashNative"
with tempfile.TemporaryDirectory(prefix="patchgram-crash-test-") as directory:
    directory = pathlib.Path(directory)
    probe = directory / "probe"
    subprocess.run([
        "xcrun", "clang", "-fobjc-arc", "-g", "-O0", "-fno-omit-frame-pointer",
        "-framework", "Foundation", "-I", str(native / "PublicHeaders"),
        str(native / "Sources/PatchgramCrashNative.m"),
        str(pathlib.Path(__file__).with_name("main.m")), "-o", str(probe)
    ], check=True)
    for kind in ("signal", "exception", "segv", "background", "trap", "clean"):
        report = directory / (kind + ".log")
        result = subprocess.run([str(probe), str(report), kind], capture_output=True, timeout=15)
        text = report.read_text()
        if kind == "clean":
            assert result.returncode == 0
            assert "\nsignal " not in text and "\nexception " not in text
        else:
            assert result.returncode < 0, (kind, result.returncode)
            for field in ("image_offset=", "uuid=", "---- report complete ----", "---- crashed thread ----", "---- thread snapshot (non-atomic) ----"):
                assert field in text, (kind, field)
            crashed = text.split("---- crashed thread ----", 1)[1].split("---- thread snapshot", 1)[0]
            assert ("is_main_thread=0x0" if kind == "background" else "is_main_thread=0x1") in crashed
            assert "physical_footprint_bytes=" in text
            if kind in ("segv", "background"):
                assert "fault_address=0x1234" in text
            if kind == "exception":
                assert "exception CrashValidation" in text
        print(kind, "PASS")
    text = (directory / "segv.log").read_text()
    frame = re.search(r"frame address=(0x[0-9a-f]+).* image=(\d+)", text)
    image = re.search(r"^image=" + frame[2] + r" load=(0x[0-9a-f]+).* uuid=([0-9a-f]+)", text, re.M)
    symbol = subprocess.check_output(["xcrun", "atos", "-arch", platform.machine(), "-o", str(probe), "-l", image[1], frame[1]], text=True)
    assert "fault" in symbol, symbol
    print("Symbolication PASS:", symbol.strip())
