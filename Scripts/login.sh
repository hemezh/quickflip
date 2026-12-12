#!/bin/bash
set -euo pipefail
label=org.quickflip.switcher
item="$HOME/Library/LaunchAgents/$label.plist"
app="$HOME/Applications/QuickFlip.app"
case "${1:-}" in
    enable)
        test -x "$app/Contents/MacOS/QuickFlip"
        mkdir -p "$HOME/Library/LaunchAgents"
        if [[ -e "$item" ]]; then
            echo "Login item already present at $item"
            exit 1
        fi
        plutil -create xml1 "$item"
        plutil -insert Label -string "$label" "$item"
        plutil -insert ProgramArguments -array "$item"
        plutil -insert ProgramArguments.0 -string /usr/bin/open "$item"
        plutil -insert ProgramArguments.1 -string -g "$item"
        plutil -insert ProgramArguments.2 -string "$app" "$item"
        plutil -insert RunAtLoad -bool YES "$item"
        plutil -insert LimitLoadToSessionType -string Aqua "$item"
        plutil -insert AssociatedBundleIdentifiers -string "$label" "$item"
        plutil -lint "$item"
        ;;
    disable)
        test "$(plutil -extract Label raw "$item")" = "$label"
        rm "$item"
        ;;
    *) echo "Usage: $0 enable|disable"; exit 2 ;;
esac
