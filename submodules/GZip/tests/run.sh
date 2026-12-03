#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
clang -fobjc-arc -g -fsanitize=address,undefined -framework Foundation -lz -I"$root/Sources" "$root/Sources/GZip.m" "$root/tests/validation.m" -o "$work/test"
"$work/test"
