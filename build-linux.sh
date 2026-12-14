#!/usr/bin/env bash
# 无 Apple SDK 时的 Linux 交叉编译：用 CodaShareStub.h 的最小声明 +
# 空 .tbd 桩链接，符号在 Coda 进程内动态解析（-undefined dynamic_lookup）。
# 产物与 macOS 构建同为 arm64 iOS dylib；正式发布建议再用 Makefile 在
# macOS / GitHub Actions 上编一遍对照。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/stubs
for fw in Foundation UIKit QuartzCore MediaPlayer CoreImage Photos; do
  mkdir -p "build/stubs/$fw.framework"
  cat > "build/stubs/$fw.framework/$fw.tbd" <<EOF
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: '/System/Library/Frameworks/$fw.framework/$fw'
exports:
  - targets: [ arm64-ios ]
    symbols: [ ]
...
EOF
done
cat > build/stubs/libSystem.tbd <<'EOF'
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: '/usr/lib/libSystem.B.dylib'
exports:
  - targets: [ arm64-ios ]
    symbols: [ ]
...
EOF
cat > build/stubs/libobjc.tbd <<'EOF'
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: '/usr/lib/libobjc.A.dylib'
exports:
  - targets: [ arm64-ios ]
    symbols: [ ]
...
EOF

LD64="$(command -v ld64.lld || command -v ld64.lld-23 || true)"
if [ -z "$LD64" ]; then echo "需要 ld64.lld（LLVM）" >&2; exit 1; fi

clang -target arm64-apple-ios16.2 -fobjc-arc -fblocks -O2 -Wall -Wextra \
  -Wno-unused-parameter -c CodaShare.m -o build/CodaShare.o
clang -target arm64-apple-ios16.2 -fuse-ld="$LD64" -dynamiclib -nodefaultlibs \
  -undefined dynamic_lookup -Fbuild/stubs -Lbuild/stubs \
  -framework Foundation -framework UIKit -framework QuartzCore \
  -framework MediaPlayer -framework CoreImage -framework Photos -lobjc -lSystem \
  -Wl,-install_name,@rpath/CodaShare.dylib \
  -Wl,-platform_version,ios,16.2,17.0 \
  -o build/CodaShare.dylib build/CodaShare.o
file build/CodaShare.dylib
# 防回归：这些符号在 iOS 上不存在（宏/inline），出现即声明写错。
if strings -a build/CodaShare.dylib | grep -q '_dispatch_get_main_queue'; then
  echo "错误：dylib 引用了不存在的 _dispatch_get_main_queue" >&2; exit 1
fi
