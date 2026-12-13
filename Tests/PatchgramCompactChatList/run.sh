#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
compact_test_dir=$(mktemp -d /tmp/pg-compact-tests.XXXXXX)
trap 'rm -rf "$compact_test_dir"' EXIT
xcrun swiftc submodules/ChatListUI/Sources/Node/PatchgramCompactChatListLayout.swift Tests/PatchgramCompactChatList/main.swift -o "$compact_test_dir/tests"
"$compact_test_dir/tests"
swiftc -emit-library -emit-module -module-name SwiftSignalKit submodules/SSignalKit/SwiftSignalKit/Source/*.swift -o "$compact_test_dir/libSwiftSignalKit.dylib" -emit-module-path "$compact_test_dir/SwiftSignalKit.swiftmodule"
python3 build-system/Make/PatchgramConfiguration.py build-system/template_minimal_development_configuration.json "$compact_test_dir/PatchgramBuildConfiguration.swift"
swiftc -I "$compact_test_dir" -L "$compact_test_dir" -lSwiftSignalKit submodules/TelegramCore/Sources/PatchgramConst.swift "$compact_test_dir/PatchgramBuildConfiguration.swift" submodules/TelegramCore/Sources/PatchgramPremiumLease.swift submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift submodules/TelegramCore/Sources/PatchgramRuntime.swift Tests/PatchgramPremiumLease/TelegramTypesStub.swift Tests/PatchgramCompactChatList/Runtime/main.swift -o "$compact_test_dir/runtime-tests"
"$compact_test_dir/runtime-tests"
