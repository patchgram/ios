#!/usr/bin/env python3
"""Run the production sticker snapshot methods against real simulator UIKit."""
import argparse
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
NODES = ("ChatMessageAnimatedStickerItemNode", "ChatMessageStickerItemNode")
CASES = (
    "zeroWidth", "zeroHeight", "empty", "negativeWidth", "negativeHeight",
    "nanWidth", "nanHeight", "infiniteWidth", "infiniteHeight", "valid",
)


def output(*arguments):
    return subprocess.check_output(arguments, text=True).strip()


def snapshot_method(name):
    source = (ROOT / f"submodules/TelegramUI/Components/Chat/{name}/Sources/{name}.swift").read_text()
    start = source.index("    override public func makeContentSnapshot()")
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    # The fixture owns a plain class, but the method body is unchanged.
    return source[start:end].replace("override public func", "func", 1)


def create_simulator():
    runtimes = json.loads(output("xcrun", "simctl", "list", "runtimes", "--json"))["runtimes"]
    runtimes = sorted(
        (r for r in runtimes if r["isAvailable"] and r.get("platform") == "iOS" and int(r["version"].split(".")[0]) >= 17),
        key=lambda r: tuple(int(part) for part in r["version"].split(".")),
        reverse=True,
    )
    for runtime in runtimes:
        devices = [d for d in runtime.get("supportedDeviceTypes", []) if d.get("productFamily") == "iPhone"]
        if devices:
            return output("xcrun", "simctl", "create", "StickerSnapshotSafety", devices[0]["identifier"], runtime["identifier"])
    raise RuntimeError("No available iOS runtime with an iPhone device type. Install one in Xcode or pass --simulator UDID.")


def require_booted_simulator(identifier):
    devices = json.loads(output("xcrun", "simctl", "list", "devices", "--json"))["devices"]
    for runtime, entries in devices.items():
        for device in entries:
            if device["udid"] == identifier:
                if ".iOS-" in runtime and device["state"] == "Booted" and device["isAvailable"]:
                    return
                raise RuntimeError("The supplied simulator must already be booted and run iOS; its state will not be changed.")
    raise RuntimeError("The supplied simulator UDID was not found.")


def run_tests(simulator):
    fixture = (Path(__file__).parent / "main.swift").read_text()
    sdk = output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    with tempfile.TemporaryDirectory(prefix="sticker-snapshot-safety-") as directory:
        folder = Path(directory)
        for name in NODES:
            main = folder / "main.swift"
            main.write_text(fixture.replace("// PRODUCTION_SNAPSHOT_METHOD", snapshot_method(name)))
            executable = folder / name
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-sdk", sdk,
                "-target", f"{platform.machine()}-apple-ios17.0-simulator",
                str(main), "-o", str(executable),
            ], check=True, env={**os.environ, "SDKROOT": sdk})
            for case in CASES:
                result = subprocess.run(
                    ["xcrun", "simctl", "spawn", simulator, str(executable), case],
                    capture_output=True, text=True, timeout=30,
                )
                if result.returncode:
                    raise RuntimeError(f"{name}/{case} failed ({result.returncode}):\n{result.stdout}{result.stderr}")
                print(f"{name}: {result.stdout.strip()}", flush=True)
    print(f"PASS: {len(NODES) * len(CASES)} snapshot checks", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", metavar="UDID", help="Use this already booted iOS simulator without changing its state.")
    args = parser.parse_args()
    owned_simulator = None
    try:
        if args.simulator:
            require_booted_simulator(args.simulator)
            simulator = args.simulator
        else:
            owned_simulator = create_simulator()
            simulator = owned_simulator
            print(f"Created disposable simulator {simulator}", flush=True)
            subprocess.run(["xcrun", "simctl", "boot", simulator], check=True)
            boot = subprocess.run(["xcrun", "simctl", "bootstatus", simulator, "-b"], capture_output=True, text=True)
            if boot.returncode:
                raise RuntimeError(f"Simulator boot failed:\n{boot.stdout}{boot.stderr}")
        run_tests(simulator)
    finally:
        if owned_simulator:
            # Only the simulator created by this invocation is touched.
            subprocess.run(["xcrun", "simctl", "shutdown", owned_simulator], capture_output=True)
            subprocess.run(["xcrun", "simctl", "delete", owned_simulator], check=True)
            print(f"Removed disposable simulator {owned_simulator}", flush=True)


if __name__ == "__main__":
    def interrupted(signum, frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupted)
    main()
