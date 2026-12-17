#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash ./Scripts/build.sh
app=".build/package/SplitBar.app"
plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
case "$version" in *.*.0) version="${version%.0}" ;; esac
tools=(.build/artifacts/*/Sparkle/bin)
key_account=dev.splitbar.updates
public_key="$("${tools[0]}/generate_keys" --account "$key_account" -p)"
if [[ "$public_key" != "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" ]]; then
  printf '%s\n' 'The release signing key must match the public key in Resources/Info.plist.' >&2
  exit 1
fi
bash ./Scripts/package-dmg.sh
# Isolate this release so previous disk images are never moved or re-signed.
work="$(mktemp -d "$PWD/.build/appcast.XXXXXX")"
trap 'rm -rf "$work"' EXIT
image="SplitBar-$version.dmg"
ln "dist/$image" "$work/$image"
"${tools[0]}/generate_appcast" --account "$key_account" --maximum-deltas 0 \
  --download-url-prefix "https://github.com/Heon0420/SplitBar/releases/download/v$version/" "$work"
"${tools[0]}/sign_update" --account "$key_account" --verify "$work/appcast.xml"
mv "$work/appcast.xml" dist/appcast.xml
printf 'Attach dist/%s and dist/appcast.xml to the same GitHub release tagged v%s.\n' "$image" "$version"
