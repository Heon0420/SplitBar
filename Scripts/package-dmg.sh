#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app=".build/package/SplitBar.app"
if [ ! -d "$app" ]; then
  printf '%s\n' 'Build SplitBar with ./Scripts/build.sh first.' >&2
  exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
case "$version" in *.*.0) version="${version%.0}" ;; esac
output="dist/SplitBar-${version}.dmg"
mkdir -p .build dist
work="$(mktemp -d "$PWD/.build/installer.XXXXXX")"
mountpoint="$work/volume"
layout_volume="SplitBar Layout ${work##*.}"
mounted=false
stage="$work/stage"
cleanup() {
  if [ "$mounted" = true ]; then
    hdiutil detach "$mountpoint" -quiet || return
  fi
  python3 - "$work" <<'PY'
import shutil
import sys
shutil.rmtree(sys.argv[1])
PY
}
trap cleanup EXIT

mkdir -p "$stage/.background" "$mountpoint"
ditto "$app" "$stage/SplitBar.app"
ln -s /Applications "$stage/Applications"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
printf '%s:%s\n' "$bundle_id" "$build" > "$stage/.splitbar-installer"
swift Scripts/MakeDMGBackground.swift "$work/Install-1x.tiff" "$work/Install-2x.tiff"
tiffutil -cathidpicheck "$work/Install-1x.tiff" "$work/Install-2x.tiff" -out "$stage/.background/Install.tiff"
hdiutil create -quiet -fs HFS+ -size 40m -volname "$layout_volume" -srcfolder "$stage" -format UDRW "$work/layout.dmg"
hdiutil attach -quiet -noautoopen -nobrowse -mountpoint "$mountpoint" "$work/layout.dmg"
mounted=true

osascript - "$mountpoint" <<'APPLESCRIPT'
on run argv
    set mountPath to item 1 of argv
    set installerFolder to POSIX file mountPath as alias
    set artwork to POSIX file (mountPath & "/.background/Install.tiff") as alias
    tell application "Finder"
        open installerFolder
        delay 0.4
        set installerWindow to container window of installerFolder
        set current view of installerWindow to icon view
        set toolbar visible of installerWindow to false
        set statusbar visible of installerWindow to false
        set bounds of installerWindow to {180, 140, 800, 500}
        tell icon view options of installerWindow
            set arrangement to not arranged
            set icon size to 104
            set background picture to artwork
        end tell
        set position of item "SplitBar.app" of installerFolder to {170, 210}
        set position of item "Applications" of installerFolder to {450, 210}
        update installerFolder without registering applications
        delay 1
        close installerWindow
    end tell
end run
APPLESCRIPT

test -s "$mountpoint/.DS_Store"
# Keep Finder's scripting target unique even if a previous SplitBar image is mounted.
diskutil rename "$mountpoint" SplitBar >/dev/null
hdiutil detach "$mountpoint" -quiet
mounted=false
hdiutil convert "$work/layout.dmg" -quiet -format UDZO -imagekey zlib-level=9 -o "$work/finished.dmg"
hdiutil verify "$work/finished.dmg" -quiet
mv -f "$work/finished.dmg" "$output"
printf 'Built: %s/%s\n' "$PWD" "$output"
