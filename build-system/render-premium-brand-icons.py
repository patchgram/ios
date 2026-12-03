#!/usr/bin/env python3
"""Render Patchgram Premium hero assets with the iOS 27 Icon Composer treatment."""

import json
from pathlib import Path
import subprocess


def main():
    root = Path(__file__).resolve().parent.parent
    developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
    tool = developer.parent / "Applications/Icon Composer.app/Contents/Executables/ictool"
    for brand in ("Patchgram",):
        source = root / "Telegram/Telegram-iOS" / f"{brand}Premium.icon"
        destination = root / "submodules/TelegramUI/Images.xcassets" / f"{brand}PremiumHeroIcon.imageset"
        catalog = json.loads((destination / "Contents.json").read_text())
        for image in catalog["images"]:
            dark = any(appearance.get("value") == "dark" for appearance in image.get("appearances", []))
            subprocess.run([
                str(tool), str(source), "--export-image",
                "--output-file", str(destination / image["filename"]),
                "--platform", "iOS", "--rendition", "Dark" if dark else "Default",
                "--width", "128", "--height", "128", "--scale", image["scale"].removesuffix("x"),
                "--design-generation", "27",
            ], check=True, stdout=subprocess.DEVNULL)
        print(f"Rendered {brand} Premium: iOS 27, light/dark, 1x/2x/3x")


if __name__ == "__main__":
    main()
