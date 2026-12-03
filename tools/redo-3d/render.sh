#!/bin/bash
# Builds and runs the Redo 3D tools on macOS with the client's own SceneKit code.
#   render.sh recipes <out> [1,2,...]          export recipe JSON + render model angles
#   render.sh preview <out>                    render the built-in model and its poster
#   render.sh video <out> <recipes> [px] [s]   render animated PNG sequences
set -euo pipefail
TOOL="$1"; shift
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$REPO/submodules/PatchgramLegacyUI/Sources"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Bundle(for:) in a command-line tool resolves to the executable's directory.
mkdir -p "$WORK/PatchgramRedo3D.bundle"
cp "$REPO/submodules/PatchgramLegacyUI/Resources/Redo3D/"* "$WORK/PatchgramRedo3D.bundle/"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.patchgram.Redo3D</string></dict></plist>\n' > "$WORK/PatchgramRedo3D.bundle/Info.plist"
SOURCES=("$SRC/PatchgramRedoMesh.swift" "$SRC/PatchgramRedoBuiltinModel.swift")
if [ "$TOOL" != "preview" ]; then SOURCES+=("$SRC/PatchgramRedoScene.swift"); fi
xcrun swiftc -O -o "$WORK/$TOOL" "$REPO/tools/redo-3d/$TOOL/"*.swift "${SOURCES[@]}"
mkdir -p "$1"
"$WORK/$TOOL" "$@"
