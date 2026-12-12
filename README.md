# QuickFlip

Use **⌘Tab** to switch between individual windows on macOS. Tap once to return to the previous window, even when both windows belong to the same app. Hold ⌘ to see a compact list.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/quickflip.png">
  <img src="docs/quickflip-light.png" width="444" alt="QuickFlip showing two Chrome inboxes and two Claude windows, labeled Cedar and Orbit">
</picture>

Profile badges appear before the title, so you can tell two inboxes apart at a glance. The screenshot uses fictional profiles.

## Controls

| Action | Shortcut |
| --- | --- |
| Return to the previous window | Tap ⌘Tab |
| Browse windows | Hold ⌘ and press Tab or ⇧Tab |
| Focus the highlighted window | Release ⌘ |
| Switch immediately | Click anywhere on a row |
| Leave the current window in focus | Press Esc while holding ⌘ |

Scroll to see more windows. Moving the pointer over a row leaves the keyboard selection intact.

## Install from source

Requires macOS 14 or later and Apple Command Line Tools. There are no third-party dependencies. Clone or download this repository, then run these commands from its root directory.

```sh
./Scripts/test.sh
./Scripts/build.sh
mkdir -p ~/Applications
ditto dist/QuickFlip.app ~/Applications/QuickFlip.app
open ~/Applications/QuickFlip.app
```

1. Quit other ⌘Tab switchers such as AltTab or Contexts.
2. In **System Settings → Privacy & Security**, allow QuickFlip under **Device Control and Data Access** or **Accessibility**. It needs this permission to list and focus windows.
3. Open the QuickFlip menu bar icon and check for **⌘Tab active**. Pause or quit to restore the macOS switcher.

To start at login, run `./Scripts/login.sh enable`. To undo it, run `./Scripts/login.sh disable`. The change applies at the next login.

Quit QuickFlip before replacing an existing copy. The build uses an ad hoc signature by default. If macOS stops recognizing a rebuilt copy, remove the old entry in Privacy & Security and add the new app. To use your own signing identity, set `SIGN_IDENTITY` before building.

## How it works

QuickFlip keeps a list of recent windows in memory and freezes the order while you cycle. A quick tap switches on key release. Only drawing the list waits 55 ms, so it rarely flashes during a quick switch. A second Tab shows the list immediately.

- **Chrome** badges use the profile name or account domain when Chrome includes it in the window title.
- **Claude Desktop** shows **Personal** for the default instance. For separate instances, QuickFlip reads the profile folder from the `--user-data-dir` launch argument. A path ending in `Cedar/Desktop` produces a **Cedar** badge.

## Privacy and compatibility

QuickFlip runs locally. It reads window titles and listens for shortcut keys. It makes no network requests, records no keystrokes, and needs no Screen Recording permission. A temporary file at `~/Library/Caches/org.quickflip.switcher-status.json` contains the process ID, switcher status, counts and timings. QuickFlip removes it on normal exit.

QuickFlip relies on undocumented macOS functions for window IDs, shortcut control and activation. System updates can affect compatibility. A helper restores the native shortcuts if QuickFlip crashes. Some apps expose only a subset of their windows. Switching Spaces or restoring minimized windows can take longer.

## Development

- `./Scripts/test.sh` checks rapid switching, ordering, cancellation, click selection and profile parsing.
- `./Scripts/preview.sh` renders the real list in light and dark mode using sample data. It writes both PNGs to `.build/` without capturing the desktop.
- `./Scripts/build-focus-check.sh` builds `.build/checks/FocusCheck.app`. Open it to measure 100 focus changes between two test windows. This test excludes keyboard delivery, cross-process scheduling and display refresh.

[MIT license](LICENSE)
