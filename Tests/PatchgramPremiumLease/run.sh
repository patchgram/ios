#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
BUILD_DIR=$(mktemp -d /tmp/patchgram-premium-lease-tests.XXXXXX)
trap 'rm -rf "$BUILD_DIR"' EXIT
swiftc -emit-library -emit-module -module-name SwiftSignalKit submodules/SSignalKit/SwiftSignalKit/Source/*.swift -o "$BUILD_DIR/libSwiftSignalKit.dylib" -emit-module-path "$BUILD_DIR/SwiftSignalKit.swiftmodule"
# The backend's routes and keys come from the build configuration; tests use the template's placeholders.
python3 build-system/Make/PatchgramConfiguration.py build-system/template_minimal_development_configuration.json "$BUILD_DIR/PatchgramBuildConfiguration.swift"
CONSTANTS="submodules/TelegramCore/Sources/PatchgramConst.swift $BUILD_DIR/PatchgramBuildConfiguration.swift"
run() { codesign -f -s - "$1" 2>/dev/null; DYLD_LIBRARY_PATH="$BUILD_DIR" "$1"; }
swiftc -DDEBUG -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit $CONSTANTS submodules/TelegramCore/Sources/PatchgramPremiumLease.swift submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift submodules/TelegramCore/Sources/PatchgramRuntime.swift submodules/TelegramCore/Sources/PatchgramPremiumOperationScope.swift Tests/PatchgramPremiumLease/TelegramTypesStub.swift Tests/PatchgramPremiumLease/main.swift -o "$BUILD_DIR/tests"
run "$BUILD_DIR/tests"
swiftc -emit-library -emit-module -module-name ZipArchive Tests/PatchgramPremiumLease/ExportStore/ZipArchiveStub.swift -o "$BUILD_DIR/libZipArchive.dylib" -emit-module-path "$BUILD_DIR/ZipArchive.swiftmodule"
swiftc -I "$BUILD_DIR" -L "$BUILD_DIR" -lZipArchive submodules/PatchgramSettingsUI/Sources/PatchgramExportedChatsStore.swift Tests/PatchgramPremiumLease/ExportStore/main.swift -o "$BUILD_DIR/export-tests"
"$BUILD_DIR/export-tests"
clang++ -std=c++17 -I . Tests/PatchgramPremiumLease/Native/main.cpp -o "$BUILD_DIR/native-audio-tests"
"$BUILD_DIR/native-audio-tests"

# RuntimeExpiry is stale: it observes PatchgramRuntime.alwaysOfflineSignal, removed in 1ee56c6d48.
# swiftc -DDEBUG -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit $CONSTANTS submodules/TelegramCore/Sources/PatchgramPremiumLease.swift submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift submodules/TelegramCore/Sources/PatchgramRuntime.swift submodules/TelegramCore/Sources/PatchgramPremiumOperationScope.swift Tests/PatchgramPremiumLease/TelegramTypesStub.swift Tests/PatchgramPremiumLease/RuntimeExpiry/main.swift -o "$BUILD_DIR/runtime-expiry-tests"
# run "$BUILD_DIR/runtime-expiry-tests"
swiftc -DDEBUG -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit $CONSTANTS submodules/TelegramCore/Sources/PatchgramPremiumLease.swift submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift submodules/TelegramCore/Sources/PatchgramRuntime.swift submodules/TelegramCore/Sources/PatchgramPremiumOperationScope.swift Tests/PatchgramPremiumLease/TelegramTypesStub.swift Tests/PatchgramPremiumLease/RuntimeReads/main.swift -o "$BUILD_DIR/runtime-reads-tests"
run "$BUILD_DIR/runtime-reads-tests"
swiftc -emit-library -emit-module -module-name Postbox Tests/PatchgramPremiumLease/DeletedMessages/PostboxStub.swift -o "$BUILD_DIR/libPostbox.dylib" -emit-module-path "$BUILD_DIR/Postbox.swiftmodule"
swiftc -DDEBUG -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit -lPostbox $CONSTANTS submodules/TelegramCore/Sources/PatchgramPremiumLease.swift submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift submodules/TelegramCore/Sources/PatchgramRuntime.swift submodules/TelegramCore/Sources/State/PatchgramExtendedState.swift Tests/PatchgramPremiumLease/TelegramTypesStub.swift Tests/PatchgramPremiumLease/DeletedMessages/DeletedMessageTypesStub.swift Tests/PatchgramPremiumLease/DeletedMessages/main.swift -o "$BUILD_DIR/deleted-message-tests"
run "$BUILD_DIR/deleted-message-tests"

python3 - "$BUILD_DIR/ContentSettingsValue.swift" <<'PYTEST'
import sys
from pathlib import Path
source = Path('submodules/TelegramCore/Sources/Settings/ContentSettings.swift').read_text()
source = source[source.index('public struct ContentSettings:'):source.index('    init(appConfiguration:')]
Path(sys.argv[1]).write_text('import Foundation\n' + source + '}\n')
PYTEST
swiftc "$BUILD_DIR/ContentSettingsValue.swift" Tests/PatchgramPremiumLease/ContentAccess/main.swift -o "$BUILD_DIR/content-restriction-tests"
"$BUILD_DIR/content-restriction-tests"
