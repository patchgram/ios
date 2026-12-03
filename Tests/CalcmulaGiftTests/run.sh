#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
binary=$(mktemp "${TMPDIR:-/tmp}/patchgram-calcmula-tests.XXXXXX")
trap 'rm -f "$binary"' EXIT
xcrun swiftc -swift-version 5 \
  "$repo/submodules/PatchgramChatFeatures/Sources/PatchgramCalcmulaGiftConversion.swift" \
  "$repo/submodules/PatchgramChatFeatures/Sources/PatchgramCalcmulaEmojiDictionary.swift" \
  "$repo/Tests/CalcmulaGiftTests/main.swift" -o "$binary"
"$binary"
