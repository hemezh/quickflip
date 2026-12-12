#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/local
bundle=dist/QuickFlip.app
mkdir -p "$out" "$bundle/Contents/MacOS"
swiftc -j 2 -O -parse-as-library -emit-module -emit-object -module-name FlipCore Sources/FlipCore/Switching.swift -emit-module-path "$out/FlipCore.swiftmodule" -o "$out/FlipCore.o"
swiftc -j 2 -O -whole-module-optimization -I "$out" Sources/QuickFlip/*.swift "$out/FlipCore.o" -o "$bundle/Contents/MacOS/QuickFlip"
cp Info.plist "$bundle/Contents/"
codesign --force --sign "${SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
