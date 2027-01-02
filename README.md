# SplitBar 2.1.2
<p align="center">
  <img src="icon2.png" width="128" alt="SplitBar Icon">
</p>

<h1 align="center">SplitBar</h1>

<p align="center">
  <strong>Arrange and resize windows from the menu bar.</strong>
</p>

SplitBar arranges two or three windows and lets you resize adjacent windows with a shared divider.

### What's new in 2.1.2

- Hide the SplitBar icon directly from the menu bar popover’s **More** menu.
- To show the icon again, reopen SplitBar from Finder or Spotlight and enable **Show menu bar icon** in **Settings → General**.

[Download SplitBar 2.1.2 for Mac](https://github.com/Heon0420/SplitBar/releases/download/v2.1.2/SplitBar-2.1.2.dmg) · [Release notes](https://github.com/Heon0420/SplitBar/releases/tag/v2.1.2)

### Features

- Automatic two- and three-window layouts, including T-shaped splits
- Linked dividers with live resizing or a preview guide
- Edge snapping, customizable shortcuts, and display transfer
- A menu bar palette, per-app rules, and configurable accents

### Platform

- macOS 13 or later
- Apple Silicon

## Try the divider

![SplitBar illustration showing two windows and a shared divider](Docs/SplitBar-promo.png)

Choose **Open practice windows** from the menu bar palette’s **…** menu to try linked resizing with two sample windows.

## Installation

1. Open `SplitBar-2.1.2.dmg` and drag **SplitBar** into **Applications**.
2. Launch SplitBar from Applications. Click **Permission Settings** to open the app-control page for your macOS version. In Privacy & Security, look for **Accessibility** on macOS 13–26, **Device Control and Data Access** on macOS 27.0–27.2, or **System & App Protection Override** on macOS 27.3. If SplitBar is missing from the list, use the add button and select the installed app.
3. Select one window and press `⌃⌥←`. Select another window and press `⌃⌥→`. Drag the divider between them to resize both windows.

The first launch opens a short tutorial. You can reopen it from **Help** in the menu bar palette’s **…** menu. That menu also opens two practice windows. The right practice window has a minimum width of 420 pt.

If Magnet is running, SplitBar pauses to avoid shortcut and drag conflicts. Quit Magnet manually or use the button in SplitBar Settings. If you eject the installer disk while the installed copy of SplitBar is running, SplitBar asks whether to move the DMG to the Trash.

The GitHub installer is self-signed. If you’re upgrading from an earlier build, macOS may ask you to grant Accessibility access again.

## Updates

To install manually, use the [latest GitHub release](https://github.com/Heon0420/SplitBar/releases/latest). Under **Settings → Sync & About**, you can check for updates now or turn daily checks on or off. When a newer release is available, confirm the download and installation in the update window. Sparkle verifies the signed feed and disk image before installation.

To publish an update, increase both version fields in `Resources/Info.plist` and run `bash ./Scripts/release.sh` on the release Mac. Attach **both** the resulting DMG and `dist/appcast.xml` to the same stable GitHub release using the tag printed by the script. Set it as the latest release. The Sparkle EdDSA private key belongs in the release Mac’s Keychain under account `dev.splitbar.updates`. Keep a secure backup for future releases. It is separate from an Apple Developer ID certificate.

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

- Arrange windows in halves, quarters, and thirds, or create custom layouts.
- Snap windows by dragging to a screen edge. Configure the action, sensitivity, and delay for each edge. Hold Control while dragging to skip snapping.
- Drag along the bottom edge to expand a third-width layout to two thirds.
- Hover over the green window button to open a configurable placement menu.
- Move windows between displays and optionally rotate thirds on portrait displays.
- Adjust divider size, accent color, preview opacity, and animation timings. Layouts use a 2 pt gap and no outer margin by default. SplitBar may reduce the gap to fit windows at their minimum sizes.
- Ignore specific apps, pause window management, hide the menu bar icon, or start SplitBar at login.

**Fill Screen** uses the available area around the menu bar and Dock. Reopen SplitBar to access Settings after hiding its menu bar icon.

## Linked resizing

SplitBar shows dividers between adjacent windows on the same display. In a row or column of three windows, a divider can borrow space from the third window when its immediate neighbor reaches its minimum size. Dividers fade in place as another window approaches, including when restoring a window from the Dock.

In **Settings → Resize Mode**, choose live resizing or the preview guide. The preview guide applies the layout on release. Hold Option while dragging to suspend ratio snapping. In a T-shaped layout, the shared edge moves together to keep the windows aligned.

Click a divider to swap the selected windows, reset the ratio to 5:5, switch the split direction, or restore a previous arrangement. A direction change in a three-column layout acts on the selected pair. If the pair cannot fit, SplitBar restores it and reports the limit. Rotating the joined pair in a T-shaped layout can unfold all three windows into a row or column.

For automatic group placement, choose how to handle window size limits in **Settings → General → Equal splits**. SplitBar can adjust the proportions, try another layout, or reduce the window count according to the selected policy.

**Settings → Animations** controls motion. Position-only changes can animate the windows directly. Size-changing layouts apply their final frames together, and the preview can animate in guide mode. SplitBar also respects macOS Reduce Motion.

SplitBar works with standard, resizable windows. Minimized windows, full-screen windows, fixed-size windows, and certain panels are excluded. Apps that provide incomplete Accessibility information may behave differently. Window restore history lasts for the current session. If a display disconnects, restored windows are kept within an available display.

## Settings sync

Choose an iCloud Drive folder under **Settings → Sync & About**. Select the same folder on your other Macs to sync `SplitBar-settings.json`. SplitBar uses the most recently modified file and checks for updates about every five seconds. Configure login items, permissions, and the sync folder separately on each Mac.

## Build and test

Building requires Xcode or Command Line Tools with the macOS 26 SDK or later, plus Python 3. SwiftPM downloads the pinned Sparkle update framework.

```sh
chmod +x Scripts/*.sh
./Scripts/build.sh
./Scripts/package-dmg.sh
./Scripts/test.sh
```

- `.build/package/SplitBar.app` is the arm64 app used for packaging.
- `dist/SplitBar-2.1.2.dmg` is the Finder drag-to-install disk image.
- `Scripts/test.sh` runs the core tests without the full Xcode installation. With Xcode installed, you can also run `swift test`.

```sh
# Check permissions and connected displays.
./.build/package/SplitBar.app/Contents/MacOS/SplitBar --diagnose

# Quit any running copy of SplitBar before testing with the practice windows.
open .build/package/SplitBar.app --args --integration-test /tmp/splitbar-integration.json
```

See the [feature list](Docs/FEATURES.md), [test results](Docs/TESTING.md), and [release checklist](Docs/PUBLICATION-REVIEW.md).

## Sign and notarize a release

Install a Developer ID Application certificate and its private key in Keychain. Use `xcrun notarytool store-credentials SplitBarNotary` to save your notarization credentials in Keychain. Use the full Developer ID Application identity name from `security find-identity -v -p codesigning`.

```sh
export SPLITBAR_DEVELOPER_ID='Developer ID Application: YOUR NAME (TEAM_ID)'
export SPLITBAR_NOTARY_PROFILE=SplitBarNotary
./Scripts/build.sh
./Scripts/package-dmg.sh
```

When a Developer ID and notarization profile are configured, packaging writes the DMG after Apple accepts it and the ticket and Gatekeeper checks pass.

## Bug reports and license

Report bugs to [kka0490098@gmail.com](mailto:kka0490098@gmail.com). Include your macOS version, the app you were arranging, and the steps that reproduce the issue.

This project has no separate open-source license.

- [Apple Accessibility API](https://developer.apple.com/documentation/applicationservices/axuielement_h)
- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp)
