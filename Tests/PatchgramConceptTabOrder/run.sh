#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
TEST_BUILD_DIR=$(mktemp -d /tmp/patchgram-concept-tab-order.XXXXXX)
trap 'rm -rf "$TEST_BUILD_DIR"' EXIT
swiftc submodules/PatchgramPeerInfoUI/Sources/PatchgramConceptTabOrder.swift Tests/PatchgramConceptTabOrder/main.swift -o "$TEST_BUILD_DIR/tests"
"$TEST_BUILD_DIR/tests"
