#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
TEST_BUILD_DIR=$(mktemp -d /tmp/patchgram-header-layout.XXXXXX)
trap 'rm -rf "$TEST_BUILD_DIR"' EXIT
swiftc submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderLayout.swift Tests/PatchgramProfileHeaderLayout/main.swift -o "$TEST_BUILD_DIR/tests"
"$TEST_BUILD_DIR/tests"
python3 Tests/PatchgramProfileHeaderLayout/check-collapse.py
