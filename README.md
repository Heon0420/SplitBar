# SplitBar 2.0
<p align="center">
  <img src="icon2.png" width="128" alt="SplitBar Icon">
</p>

<h1 align="center">SplitBar</h1>

<p align="center">
  <strong>One handle for two windows.</strong>
</p>

<p align="center">Sometimes, you just need two windows side by side.</p>

Resizing each window individually can be tedious. SplitBar lets you resize two adjacent windows together by dragging a single divider.

One handle. Two windows. Effortless resizing.

### What's new in 2.0

- **More responsive dividers.** Drag a divider or the center of a T-shaped layout. SplitBar tracks the latest pointer position while other apps resize their windows.
- **Coordinated window motion.** Windows move and resize together during layout changes and swaps. On macOS 14 and later, animations follow the display’s refresh cycle.
- **Split direction changes.** Switch between side-by-side and stacked windows. SplitBar adjusts the ratio when needed and explains when the windows cannot fit.
- **Precise stops.** Release the divider to apply the last pointer position, subject to snapping and each app’s minimum window size.

In a two-window test on a 144 Hz display, visible window-edge changes averaged **110 per second** during group placement, up from **66** in 1.1.2. We measured ten 400 ms transitions per version. Results vary by app and display.

If normal resizing fails during a split direction change, SplitBar may briefly move the pointer to adjust a window edge. Moving the mouse or typing interrupts this fallback.

[Download SplitBar 2.0](https://github.com/Heon0420/SplitBar/releases/tag/v2.0)

### What's new in 1.1.2

- **More reliable moves between monitors.** Press **Control + Option + Command + Left or Right Arrow** to move the active window once per press. Holding the key no longer sends the window back and forth.
- **Better handling of window size limits.** When an app keeps a larger window size than requested, SplitBar keeps the window on the destination monitor if the move succeeded.

### Features

- Simple and intuitive interface
- Simultaneous window resizing
- Automatic detection of adjacent windows
- Native macOS integration

### Platform

- macOS 13 or later
- Apple Silicon

## Demo


https://github.com/user-attachments/assets/c9fc691b-c5de-4952-86e4-7cff617de28b


## Installation

1. Open `SplitBar-2.0.dmg` and drag **SplitBar** into **Applications**.
2. Launch SplitBar from Applications. Click **Grant Access**, then choose **Open System Settings** in the macOS prompt and enable SplitBar under **Accessibility**. If permission is still missing, reveal the running app in Finder from SplitBar Settings and add that copy to the Accessibility list.
3. Select one window and press `⌃⌥←`. Select another window and press `⌃⌥→`. Drag the divider between them to resize both windows.

The first launch opens a short tutorial. You can reopen it from **Help** in the menu bar palette’s **…** menu. That menu also opens two practice windows. The right practice window has a minimum width of 420 pt.

If Magnet is running, SplitBar pauses to avoid shortcut and drag conflicts. Quit Magnet manually or use the button in SplitBar Settings. If you eject the installer disk while the installed copy of SplitBar is running, SplitBar asks whether to move the DMG to the Trash.

The GitHub installer is self-signed. If you’re upgrading from an earlier build, macOS may ask you to grant Accessibility access again.

## Updates

If you are using 1.0, download and install 2.0 from GitHub. Under **Settings → Sync & About**, you can check for updates now or turn daily checks on or off. When a newer release is available, confirm the download and installation in the update window. Sparkle verifies the signed feed and disk image before installation.

To publish an update, increase both version fields in `Resources/Info.plist` and run `./Scripts/release.sh` on the release Mac. Attach **both** the resulting DMG and `dist/appcast.xml` to the same stable GitHub release using the tag printed by the script. Set it as the latest release. The Sparkle EdDSA private key belongs in the release Mac’s Keychain under account `dev.splitbar.updates`. Keep a secure backup for future releases. It is separate from an Apple Developer ID certificate.

## Default shortcuts

The menu bar palette contains layouts for multiple windows and placement controls for the active window. You can customize or remove shortcuts in **Settings → Shortcuts**.

| Action | Default shortcut |
| --- | --- |
| Left, right, top, or bottom half | `⌃⌥` + arrow key |
| Top left, top right, bottom left, bottom right | `⌃⌥⇧7` · `⌃⌥⇧9` · `⌃⌥⇧1` · `⌃⌥⇧3` |
| Left, center, or right third | `⌃⌥5` · `⌃⌥6` · `⌃⌥7` |
| Left two thirds, wide center, or right two thirds | `⌃⌥⇧4` · `⌃⌥⇧5` · `⌃⌥⇧6` |
| Arrange two or three windows | `⌃⌥2` · `⌃⌥3` |
| Arrange three windows in a T shape | `⌃⌥C` |
| Next or previous display | `⌃⌥⌘→` · `⌃⌥⌘←` |
| Fill screen or restore size | `⌃⌥↩` · `⌃⌥⌫` |

Centering a window is available in the palette and has no default shortcut. To apply the current defaults after updating, use **Restore SplitBar Default Shortcuts** in Settings.

## Window management

- Arrange windows in halves, quarters, thirds, or sixths, combine adjacent sixths, and create custom layouts.
- Snap windows by dragging to a screen edge. Configure the action, sensitivity, and delay for each edge. Hold Control while dragging to skip snapping.
- Drag along the bottom edge to expand a third-width layout to two thirds. On ultrawide displays, the bottom edge also supports combining adjacent sixths.
- Hover over the green window button to open a configurable placement menu.
- Move windows between displays and optionally rotate thirds and sixths on portrait displays.
- Adjust window gaps, outer margins, divider size, accent color, preview opacity, and animation timings.
- Ignore specific apps, pause window management, hide the menu bar icon, or start SplitBar at login.

**Fill Screen** uses the available area around the menu bar and Dock. Reopen SplitBar to access Settings after hiding its menu bar icon.

## Linked resizing

SplitBar shows dividers between adjacent windows on the same display. Each divider controls the two windows it separates. With three windows side by side, both dividers can be visible. A divider disappears when its boundary is covered by another window.

Drag the divider to resize the pair. The divider snaps near 25%, one third, 50%, two thirds, and 75%. Hold Option to suspend snapping.

Click a divider to swap the two windows, reset the ratio to 5:5, switch between side-by-side and stacked layouts, or undo the last SplitBar layout change. Undo and temporary expansion are also available in the menu bar palette’s **…** menu. You can assign an Undo shortcut in **Settings → Shortcuts**.

In a T-shaped layout, the shared edge moves together to keep the windows aligned. **Settings → General** controls ratio badges, linked resizing, intersection visibility, and how many layout changes to keep in the current session.

For group layouts, choose how to handle window size limits in **Settings → General → Equal splits**. SplitBar fits the windows to their minimum sizes. If the requested three-window layout cannot fit, it tries the other three-window layout and reports the result.

Same-display placement, swaps, ratio resets, and split direction changes can be animated. The defaults are 240 ms for swaps and 260 ms for placement and ratio resets. You can change these timings in **Settings → Animations**. Actions that move windows to another display and actions performed with macOS Reduce Motion enabled take effect immediately.

SplitBar works with standard, resizable windows. Minimized windows, full-screen windows, fixed-size windows, and certain panels are excluded. Apps that provide incomplete Accessibility information may behave differently. Window restore history lasts for the current session. If a display disconnects, restored windows are kept within an available display.

## Settings sync

Choose an iCloud Drive folder under **Settings → Sync & About**. Select the same folder on your other Macs to sync `SplitBar-settings.json`. SplitBar uses the most recently modified file and checks for updates about every five seconds. Configure login items, permissions, and the sync folder separately on each Mac.

## Build and test

Building requires Xcode or Command Line Tools with the macOS 26 SDK or later, plus Python 3. SwiftPM downloads the pinned Sparkle update framework.

```sh
./Scripts/build.sh
./Scripts/package-dmg.sh
./Scripts/test.sh
```

- `.build/package/SplitBar.app` is the arm64 app used for packaging.
- `dist/SplitBar-1.1.1.dmg` is the Finder drag-to-install disk image.
- `Scripts/test.sh` runs the core tests without the full Xcode installation. With Xcode installed, you can also run `swift test`.

```sh
# Check permissions and connected displays.
./.build/package/SplitBar.app/Contents/MacOS/SplitBar --diagnose

# Quit any running copy of SplitBar before testing with the practice windows.
open .build/package/SplitBar.app --args --integration-test /tmp/splitbar-integration.json
```

See the [feature list](Docs/FEATURES.md), [test results](Docs/TESTING.md), and [release checklist](Docs/PUBLICATION-REVIEW.md). These documents are in Korean.

## Sign and notarize a release

Install a Developer ID Application certificate and its private key in Keychain. Use `xcrun notarytool store-credentials SplitBarNotary` to save your notarization credentials in Keychain. Use the full Developer ID Application identity name from `security find-identity -v -p codesigning`.

```sh
export SPLITBAR_DEVELOPER_ID='Developer ID Application: YOUR NAME (TEAM_ID)'
export SPLITBAR_NOTARY_PROFILE=SplitBarNotary
./Scripts/build.sh
./Scripts/package-dmg.sh
```

The packaging script replaces `dist/SplitBar-1.1.1.dmg` after Apple accepts the signed disk image and it passes ticket and Gatekeeper checks.

## Bug reports and license

Report bugs to [kka0490098@gmail.com](mailto:kka0490098@gmail.com). Include your macOS version, the app you were arranging, and the steps that reproduce the issue.

This project has no separate open-source license.

- [Apple Accessibility API](https://developer.apple.com/documentation/applicationservices/axuielement_h)
- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp)
