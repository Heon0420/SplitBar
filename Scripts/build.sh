#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
swift build -c "$configuration" --arch arm64
binary_dir="$(swift build -c "$configuration" --arch arm64 --show-bin-path)"
app=".build/package/SplitBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/SplitBar" "$app/Contents/MacOS/SplitBar"
cp Resources/Info.plist "$app/Contents/Info.plist"
icon=".build/SplitBar-AppIcon.icns"
icon_source="Resources/AppIcon.png"
if [ ! -f "$icon" ] || [ "$icon_source" -nt "$icon" ]; then
  mkdir -p .build/AppIcon.iconset
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_source" --out ".build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size*2))
    sips -z "$doubled" "$doubled" "$icon_source" --out ".build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns .build/AppIcon.iconset -o "$icon"
fi
cp -X "$icon" "$app/Contents/Resources/AppIcon.icns"
cp Resources/Localizations.json "$app/Contents/Resources/"
helper="$app/Contents/Resources/SplitBarDemo.app"
mkdir -p "$helper/Contents/MacOS"
mkdir -p "$helper/Contents/Resources"
cp Resources/Localizations.json "$helper/Contents/Resources/"
cp -X "$icon" "$helper/Contents/Resources/AppIcon.icns"
cp "$binary_dir/SplitBar" "$helper/Contents/MacOS/SplitBar"
cp Resources/Info.plist "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.splitbar.practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName SplitBar Practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName SplitBar Practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :LSUIElement false' "$helper/Contents/Info.plist"
# Ad-hoc signing is suitable for a local build. Distribution requires a Developer ID.
xattr -dr com.apple.FinderInfo "$app" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$app" 2>/dev/null || true
codesign --force --sign - "$helper"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
printf '\nBuilt: %s/%s\n' "$PWD" "$app"
