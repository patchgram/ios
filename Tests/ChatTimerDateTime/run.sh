#!/bin/sh
set -eu
repo_path=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
test_dir=$(mktemp -d /tmp/patchgram-date-time.XXXXXX)
trap 'rm -f "$test_dir/test"; rmdir "$test_dir"' EXIT
swiftc "$repo_path/submodules/TelegramUI/Components/ChatTimerScreen/Sources/ChatTimerDateTime.swift" "$repo_path/Tests/ChatTimerDateTime/main.swift" -o "$test_dir/test"
"$test_dir/test"
