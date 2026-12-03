#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
round_test_dir=$(mktemp -d /tmp/pg-round-stabilization.XXXXXX)
trap 'rm -rf "$round_test_dir"' EXIT
xcrun swiftc submodules/Camera/CameraLegacy/Sources/RoundVideoStabilizationFormat.swift Tests/RoundVideoStabilization/main.swift -o "$round_test_dir/tests"
"$round_test_dir/tests"
