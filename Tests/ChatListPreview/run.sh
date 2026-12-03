#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUILD_DIR=$(mktemp -d /tmp/patchgram-chat-list-tests.XXXXXX)
trap 'rm -rf "$BUILD_DIR"' EXIT
xcrun swiftc -emit-library -emit-module -module-name SwiftSignalKit submodules/SSignalKit/SwiftSignalKit/Source/*.swift -o "$BUILD_DIR/libSwiftSignalKit.dylib" -emit-module-path "$BUILD_DIR/SwiftSignalKit.swiftmodule"
python3 - "$BUILD_DIR/main.swift" <<'PY'
from pathlib import Path
import sys
source = Path('submodules/ChatListUI/Sources/Node/ChatListNodeLocation.swift').read_text()
start = source.index('private func chatListNodeViewUpdateHiding')
end = source.index('private func chatListNodeViewUpdateWithCommunitySummaries', start)
producer = source[start:end]
postbox = Path('submodules/Postbox/Sources/Postbox.swift').read_text()
start = postbox.index('    fileprivate func scanTopMessages(')
end = postbox.index('    fileprivate func scanMessageAttributes(', start)
scanner = postbox[start:end]
entries = Path('submodules/ChatListUI/Sources/Node/ChatListNodeEntries.swift').read_text()
start = entries.index('        var updatedMessages = entry.messages')
end = entries.index('        var updatedCombinedReadState', start)
consumer = 'func displayedMessages(_ entry: EngineChatList.Item) -> [EngineMessage] {\n' + entries[start:end] + '\nreturn updatedMessages\n}\n'
types = Path('Tests/ChatListPreview/Types.swift').read_text().replace('// PRODUCTION_SCANNER', scanner)
diagnostics = Path('submodules/ChatListUI/Sources/Node/PatchgramChatListDiagnostics.swift').read_text().replace('import TelegramCore\n', '')
main = Path('Tests/ChatListPreview/main.swift').read_text()
checks = Path('Tests/ChatListPreview/diagnostics.swift').read_text()
main = main.replace('if !failures.isEmpty {', checks + '\nif !failures.isEmpty {')
Path(sys.argv[1]).write_text(types + '\n' + diagnostics + '\n' + producer + '\n' + consumer + '\n' + main)
PY
xcrun swiftc -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit "$BUILD_DIR/main.swift" -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests"
