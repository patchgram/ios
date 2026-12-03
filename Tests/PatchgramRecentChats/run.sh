#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
TEST_BUILD_DIR=$(mktemp -d /tmp/patchgram-recent-chats-tests.XXXXXX)
trap 'rm -rf "$TEST_BUILD_DIR"' EXIT
swiftc submodules/TelegramCore/Sources/TelegramEngine/Messages/PatchgramRecentlyOpenedChatKey.swift submodules/ChatListUI/Sources/PatchgramRecentChatsDismissals.swift Tests/PatchgramRecentChats/main.swift -o "$TEST_BUILD_DIR/tests"
"$TEST_BUILD_DIR/tests"
