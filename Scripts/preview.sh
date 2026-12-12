#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/checks
./Scripts/test.sh
swiftc -j 2 -I "$out" Scripts/Preview.swift Sources/QuickFlip/{Windows,Panel}.swift "$out/FlipCore.o" -o "$out/Preview"
"$out/Preview"
