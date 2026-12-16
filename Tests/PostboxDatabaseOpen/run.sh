#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUILD_DIR=$(mktemp -d /tmp/patchgram-database-open-tests.XXXXXX)
trap 'rm -rf "$BUILD_DIR"' EXIT

# Compile the production SQLite implementation with the same codec as the app.
mkdir "$BUILD_DIR/sqlcipher"
cp submodules/sqlcipher/PublicHeaders/sqlcipher/sqlite3.h "$BUILD_DIR/sqlcipher/"
printf 'module sqlcipher { header "sqlite3.h" export * }\n' > "$BUILD_DIR/sqlcipher/module.modulemap"
# Keep codec initialization and SQLCipher defaults in sync with the app.
codec_flags=$(sed -n 's/^[[:space:]]*"\(-D[^"]*\)",.*/\1/p' submodules/sqlcipher/BUILD)
xcrun clang -w $codec_flags -c submodules/sqlcipher/Sources/sqlite3.c -o "$BUILD_DIR/sqlite3.o"
xcrun swiftc -emit-library -emit-module -module-name SwiftSignalKit submodules/SSignalKit/SwiftSignalKit/Source/*.swift -o "$BUILD_DIR/libSwiftSignalKit.dylib" -emit-module-path "$BUILD_DIR/SwiftSignalKit.swiftmodule"
xcrun swiftc -emit-library -emit-module -module-name CryptoUtils Tests/PostboxDatabaseOpen/CryptoUtils.swift -o "$BUILD_DIR/libCryptoUtils.dylib" -emit-module-path "$BUILD_DIR/CryptoUtils.swiftmodule"
# Reuse the production buffer implementations without pulling in the unrelated
# Postbox object coding registry and all of Telegram's model types.
python3 - "$BUILD_DIR/Buffers.swift" <<'PY'
import pathlib, sys
source = pathlib.Path('submodules/Postbox/Sources/Coding.swift').read_text()
start = source.index('private let emptyMemory =')
end = source.index('\nenum ValueType:', start)
pathlib.Path(sys.argv[1]).write_text('import Foundation\n' + source[start:end])
PY
xcrun swiftc -I "$BUILD_DIR" -L "$BUILD_DIR" -lSwiftSignalKit -lCryptoUtils -framework Security \
  "$BUILD_DIR/sqlite3.o" "$BUILD_DIR/Buffers.swift" \
  submodules/Postbox/Sources/Database.swift \
  submodules/Postbox/Sources/SqliteValueBoxReencryption.swift \
  submodules/Postbox/Sources/SqliteValueBox.swift \
  submodules/Postbox/Sources/ValueBox.swift \
  submodules/Postbox/Sources/ValueBoxKey.swift \
  submodules/Postbox/Sources/StorageBox/StorageBox.swift \
  Tests/PostboxDatabaseOpen/Types.swift Tests/PostboxDatabaseOpen/main.swift \
  -o "$BUILD_DIR/tests"
result=0
for scenario in encryption diagnostics descriptors unavailable persistent storage; do
  "$BUILD_DIR/tests" "$scenario" || result=1
done
exit "$result"
