#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/checks
./Scripts/test.sh
bundle="$out/FocusCheck.app"
mkdir -p "$bundle/Contents/MacOS"
swiftc -j 2 -O -I "$out" Scripts/FocusCheck.swift Sources/QuickFlip/{Windows,Panel,Focus,Shortcut,TabListener}.swift "$out/FlipCore.o" -o "$bundle/Contents/MacOS/FocusCheck"
sed 's/org.quickflip.switcher/org.quickflip.focuscheck/g;s/QuickFlip/FocusCheck/g;/LSUIElement/d' Info.plist > "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
