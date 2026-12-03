#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
BUILD_DIR=$(mktemp -d /tmp/pg-edit-history-test.XXXXXX)
trap 'rm -rf "$BUILD_DIR"' EXIT
mkdir "$BUILD_DIR/MurMurHash32"
cp submodules/MurMurHash32/PublicHeaders/MurMurHash32/MurMurHash32.h "$BUILD_DIR/MurMurHash32/"
printf 'module MurMurHash32 { header "MurMurHash32.h" export * }\n' > "$BUILD_DIR/MurMurHash32/module.modulemap"
xcrun clang -fobjc-arc -I "$BUILD_DIR" -c submodules/MurMurHash32/Sources/MurMurHash32.m -o "$BUILD_DIR/hash.o"
printf 'import Foundation\nfunc postboxLog(_ text: String) {}\nfunc mdb_cmp_memn(_ a: UnsafeRawPointer, _ an: Int, _ b: UnsafeRawPointer, _ bn: Int) -> Int32 { let v = memcmp(a, b, min(an, bn)); return v != 0 ? v : (an == bn ? 0 : (an < bn ? -1 : 1)) }\n' > "$BUILD_DIR/Log.swift"
# Count real WriteBuffer reallocations without adding diagnostic state to production code.
python3 - "$BUILD_DIR/Coding.swift" <<'PYCODE'
import sys
source = open("submodules/Postbox/Sources/Coding.swift").read()
source = source.replace("self.memory = realloc(self.memory, self.capacity)", "PostboxTestReallocations.record(self.capacity); self.memory = realloc(self.memory, self.capacity)")
source = source.replace("self.memory = realloc(self.memory, capacity)!", "PostboxTestReallocations.record(capacity); self.memory = realloc(self.memory, capacity)!")
source += "\npublic enum PostboxTestReallocations { public static var totalCapacity = 0; public static func record(_ size: Int) { totalCapacity += size } }\n"
open(sys.argv[1], "w").write(source)
PYCODE
xcrun swiftc -emit-library -emit-module -module-name Postbox -I "$BUILD_DIR" "$BUILD_DIR/hash.o" "$BUILD_DIR/Log.swift" "$BUILD_DIR/Coding.swift" submodules/Postbox/Sources/Utils/Decoder/*.swift submodules/Postbox/Sources/Utils/Encoder/*.swift -o "$BUILD_DIR/libPostbox.dylib" -emit-module-path "$BUILD_DIR/Postbox.swiftmodule"
xcrun swiftc -I "$BUILD_DIR" -L "$BUILD_DIR" -lPostbox submodules/TelegramCore/Sources/PatchgramExtendedAttributes.swift Tests/PatchgramEditHistoryMemory/Types.swift Tests/PatchgramEditHistoryMemory/main.swift -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests"
