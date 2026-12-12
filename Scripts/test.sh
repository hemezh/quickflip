#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/checks
mkdir -p "$out"
swiftc -parse-as-library -emit-module -emit-object -module-name FlipCore Sources/FlipCore/Switching.swift -emit-module-path "$out/FlipCore.swiftmodule" -o "$out/FlipCore.o"
swiftc -D STANDALONE -parse-as-library -I "$out" Tests/FlipCoreTests/*.swift "$out/FlipCore.o" -o "$out/CoreTests"
"$out/CoreTests"
